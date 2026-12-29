#shellcheck shell=bash
#
# Checks on root-owned host state that Home Manager cannot manage. Source,
# never execute.
#
# Both targets are plain Ubuntu and Home Manager runs unprivileged, so nothing
# outside $HOME can be expressed as a module. The fixes themselves live in
# host/ as data; this file supplies the checks that notice when one is
# missing and the apply steps bin/host-setup.sh runs, and like preflight.sh
# it knows no profile by name.

#shellcheck source=./log.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/log.sh"
#shellcheck source=./paths.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/paths.sh"

# The AppArmor profile that lets nixpkgs' bwrap keep its capabilities, the one
# Claude Code's nix wrapper puts first on its PATH. Its own file name and
# profile name: Ubuntu's bwrap-userns-restrict owns the name "bwrap" and
# /usr/bin/bwrap.
NIXFILES_BWRAP_PROFILE_SRC="${NIXFILES_HOST_DIR}/apparmor.d/nixfiles-bwrap"
NIXFILES_BWRAP_PROFILE_DST="/etc/apparmor.d/nixfiles-bwrap"

# Reports whether AppArmor strips capabilities from unprivileged user
# namespaces, as Ubuntu does by default.
# Returns:
#   0 when the restriction is active, 1 otherwise.
apparmor_restricts_userns() {
    local sysctl="/proc/sys/kernel/apparmor_restrict_unprivileged_userns"
    [[ -r ${sysctl} ]] || return 1
    [[ "$(cat -- "${sysctl}")" == "1" ]]
}

# Every nixpkgs bwrap realised in the store: Claude Code runs one of these
# (its wrapper puts it on its own PATH only, so `command -v bwrap` never
# finds it), and the profile attaches to all of them.
# Outputs:
#   Writes one executable path per line to stdout.
nix_bwrap_paths() {
    local bwrap_path
    for bwrap_path in /nix/store/*-bubblewrap-*/bin/bwrap; do
        if [[ -x ${bwrap_path} ]]; then
            printf '%s\n' "${bwrap_path}"
        fi
    done
    return 0
}

# Reports whether the nixpkgs bwraps can build the sandbox Claude Code needs.
# Tests the behaviour rather than looking for the profile file, so this stays
# honest if Ubuntu changes the mechanism again. Two levels, as Claude Code
# has: an outer sandbox with every namespace (loopback and mounts need
# capabilities there), and inside it a nested user namespace, which Claude
# Code's apply-seccomp helper creates (it writes /proc/self/setgroups, which
# needs CAP_SYS_ADMIN in the outer one). The nested one is the same bwrap, so
# it runs under the same profile, as apply-seccomp does.
# Returns:
#   0 when every nixpkgs bwrap passes, 1 when one fails or none exists.
bwrap_sandbox_works() {
    local bwrap_path found=0
    while IFS= read -r bwrap_path; do
        found=1
        "${bwrap_path}" --unshare-all --ro-bind / / --dev /dev --proc /proc --tmpfs /tmp \
            -- "${bwrap_path}" --unshare-user --ro-bind / / --dev /dev -- true \
            >/dev/null 2>&1 ||
            return 1
    done < <(nix_bwrap_paths)
    ((found > 0))
}

# Reports whether the installed profile matches the repo's. Compares contents
# rather than testing for the file, so an edit to the repo's copy shows up as
# missing until it is applied again.
# Globals:
#   NIXFILES_BWRAP_PROFILE_SRC, NIXFILES_BWRAP_PROFILE_DST - read
# Returns:
#   0 when the installed file matches, 1 when it differs or is missing.
bwrap_profile_installed() {
    cmp --silent -- "${NIXFILES_BWRAP_PROFILE_SRC}" "${NIXFILES_BWRAP_PROFILE_DST}"
}

# Explains why bwrap cannot sandbox and how to fix it.
# Arguments:
#   $1 - one line on what was observed
# Globals:
#   NIXFILES_BIN_DIR, NIXFILES_HOST_DIR - read
# Outputs:
#   Writes the explanation to stderr.
warn_missing_bwrap_profile() {
    warn "${1}"
    cat >&2 <<EOF

  Agent CLIs sandbox their shell commands with bwrap. Ubuntu sets
  kernel.apparmor_restrict_unprivileged_userns=1, and a binary with no
  AppArmor profile of its own is transitioned into
  /etc/apparmor.d/unprivileged_userns, which opens with 'audit deny
  capability'. bwrap still gets its namespaces but loses CAP_NET_ADMIN and
  CAP_SYS_ADMIN inside them, so it can neither bring up loopback nor
  bind-mount, and dies with:

    bwrap: loopback: Failed RTM_NEWADDR: Operation not permitted

  Ubuntu's own profile for /usr/bin/bwrap doesn't help: Claude Code runs
  nixpkgs' bwrap, and Ubuntu's profile denies the commands bwrap starts the
  capabilities Claude Code's apply-seccomp helper needs. The nixfiles profile,
  ${NIXFILES_BWRAP_PROFILE_DST}, covers nixpkgs' bwrap.

  Claude Code is configured with failIfUnavailable and without
  allowUnsandboxedCommands, so there is no fallback: the sandbox failing
  means every shell command fails.

  Home Manager runs unprivileged and cannot write /etc/apparmor.d. Apply the
  profile by hand, once per machine and after each change to it:

    ${NIXFILES_BIN_DIR}/host-setup.sh apply

  Background, and what that profile costs: ${NIXFILES_HOST_DIR}/README.md
EOF
}

# Installs the nixpkgs bwrap AppArmor profile and loads it.
# Globals:
#   NIXFILES_BWRAP_PROFILE_SRC, NIXFILES_BWRAP_PROFILE_DST - read
# Outputs:
#   Writes progress to stdout.
# Returns:
#   0 when bwrap can sandbox afterwards, or when there is no nixpkgs bwrap
#   to test yet; otherwise calls die and does not return.
apply_bwrap_profile() {
    if ! apparmor_restricts_userns; then
        log "AppArmor does not restrict user namespaces here; nothing to apply."
        return 0
    fi

    if bwrap_profile_installed && bwrap_sandbox_works; then
        log "bwrap already sandboxes; the profile is in place."
        return 0
    fi

    [[ -r ${NIXFILES_BWRAP_PROFILE_SRC} ]] ||
        die "No profile to install at ${NIXFILES_BWRAP_PROFILE_SRC}."

    log "Installing ${NIXFILES_BWRAP_PROFILE_DST}"
    sudo install --mode=644 --owner=root --group=root \
        -- "${NIXFILES_BWRAP_PROFILE_SRC}" "${NIXFILES_BWRAP_PROFILE_DST}"

    log "Loading the profile"
    sudo apparmor_parser --replace --write-cache -- "${NIXFILES_BWRAP_PROFILE_DST}"

    # On a fresh machine this may run before the first switch has put Claude
    # Code, and with it nixpkgs' bwrap, in the store: nothing to test yet.
    if [[ -z "$(nix_bwrap_paths)" ]]; then
        log "No nixpkgs bwrap in the store yet; run 'host-setup.sh check' after the first switch."
        return 0
    fi

    bwrap_sandbox_works ||
        die "bwrap still cannot sandbox. Look for DENIED lines in: sudo dmesg | grep apparmor"

    log "bwrap sandbox works."
}

# Reports whether the bwrap fix is in place, explaining when it is not.
# Globals:
#   NIXFILES_BWRAP_PROFILE_SRC, NIXFILES_BWRAP_PROFILE_DST - read
# Outputs:
#   Writes an explanation to stderr when the sandbox is unavailable.
# Returns:
#   0 when nothing is wrong, 1 when the fix is missing.
bwrap_fix_ok() {
    apparmor_restricts_userns || return 0

    if ! bwrap_profile_installed; then
        warn_missing_bwrap_profile "${NIXFILES_BWRAP_PROFILE_DST} is missing or differs from ${NIXFILES_BWRAP_PROFILE_SRC}."
        return 1
    fi

    # Runs during a switch too, possibly the first one, before Claude Code
    # has brought nixpkgs' bwrap into the store.
    if [[ -z "$(nix_bwrap_paths)" ]]; then
        return 0
    fi

    if ! bwrap_sandbox_works; then
        warn_missing_bwrap_profile "bwrap cannot create a sandbox, so agent CLIs will fail every command."
        return 1
    fi

    return 0
}

# Warns when the bwrap fix is missing, without failing the activation.
# Separate from bwrap_fix_ok because preflight hooks run under errexit: a
# non-zero return would abort a switch over a tool that is merely degraded,
# which is the wrong trade.
# Outputs:
#   Writes an explanation to stderr when the sandbox is unavailable.
# Returns:
#   Always 0.
check_bwrap_sandbox() {
    bwrap_fix_ok || true
}

# The udev rules that let Keymapp and Oryx reach a ZSA keyboard without root,
# where they are installed, and the group their hidraw rule grants write to.
NIXFILES_ZSA_RULES_SRC="${NIXFILES_HOST_DIR}/udev/50-zsa.rules"
NIXFILES_ZSA_RULES_DST="/etc/udev/rules.d/50-zsa.rules"
NIXFILES_ZSA_GROUP="plugdev"

# Reports whether the installed ZSA rules match the ones in this repo.
# Compares contents rather than testing for the file, so an edit to the repo's
# copy shows up as missing until it is applied again.
# Globals:
#   NIXFILES_ZSA_RULES_SRC, NIXFILES_ZSA_RULES_DST - read
# Returns:
#   0 when the installed file matches, 1 when it differs or is missing.
zsa_udev_rules_installed() {
    cmp --silent -- "${NIXFILES_ZSA_RULES_SRC}" "${NIXFILES_ZSA_RULES_DST}"
}

# Reports whether the user is a member of the group the rules grant write to.
# Asks the group database by user name rather than this process's groups: a
# new membership reaches processes only after the next login, and sandboxes
# hide supplementary groups altogether, but the fix is in place either way.
# Globals:
#   NIXFILES_ZSA_GROUP - read
# Returns:
#   0 when the user is a member, 1 otherwise.
zsa_user_in_group() {
    [[ " $(id --name --groups -- "${USER}") " == *" ${NIXFILES_ZSA_GROUP} "* ]]
}

# Explains why Keymapp cannot reach the keyboard and how to fix it.
# Arguments:
#   $1 - one line on what was observed
# Globals:
#   NIXFILES_BIN_DIR, NIXFILES_HOST_DIR, NIXFILES_ZSA_RULES_DST - read
# Outputs:
#   Writes the explanation to stderr.
warn_missing_zsa_udev_rules() {
    warn "${1}"
    cat >&2 <<EOF

  Keymapp flashes ZSA keyboards over raw USB, and it and Oryx in the browser
  talk to the keyboard's hidraw node. Both device nodes belong to root, so
  without ${NIXFILES_ZSA_RULES_DST} Keymapp does not find
  the keyboard and cannot flash it.

  Home Manager runs unprivileged and cannot write /etc/udev. Apply the rules
  by hand, once per machine:

    ${NIXFILES_BIN_DIR}/host-setup.sh apply

  Background: ${NIXFILES_HOST_DIR}/README.md
EOF
}

# Reports whether the ZSA udev fix is in place, explaining when it is not.
# Globals:
#   NIXFILES_ZSA_RULES_SRC, NIXFILES_ZSA_RULES_DST, NIXFILES_ZSA_GROUP - read
# Outputs:
#   Writes an explanation to stderr when something is missing.
# Returns:
#   0 when nothing is wrong, 1 when the fix is missing.
zsa_udev_fix_ok() {
    if ! zsa_udev_rules_installed; then
        warn_missing_zsa_udev_rules "${NIXFILES_ZSA_RULES_DST} is missing or differs from ${NIXFILES_ZSA_RULES_SRC}."
        return 1
    fi

    if ! zsa_user_in_group; then
        warn_missing_zsa_udev_rules "${USER} is not in group ${NIXFILES_ZSA_GROUP}, which the hidraw rule grants write access to."
        return 1
    fi

    return 0
}

# Warns when the ZSA udev fix is missing, without failing the activation.
# Same split as check_bwrap_sandbox: Keymapp degrading is no reason to abort
# a switch.
# Outputs:
#   Writes an explanation to stderr when something is missing.
# Returns:
#   Always 0.
check_zsa_udev_rules() {
    zsa_udev_fix_ok || true
}

# Installs the ZSA udev rules, applies them to devices already plugged in,
# and adds the user to the group they grant write access to.
# Globals:
#   NIXFILES_ZSA_RULES_SRC, NIXFILES_ZSA_RULES_DST, NIXFILES_ZSA_GROUP - read
# Outputs:
#   Writes progress to stdout, and a warning to stderr when a new group
#   membership needs a fresh login.
# Returns:
#   0 when the fix is in place afterwards; otherwise calls die and does not
#   return.
apply_zsa_udev_rules() {
    [[ -r ${NIXFILES_ZSA_RULES_SRC} ]] ||
        die "No rules to install at ${NIXFILES_ZSA_RULES_SRC}."

    if zsa_udev_rules_installed; then
        log "ZSA udev rules already installed."
    else
        log "Installing ${NIXFILES_ZSA_RULES_DST}"
        sudo install --mode=644 --owner=root --group=root \
            -- "${NIXFILES_ZSA_RULES_SRC}" "${NIXFILES_ZSA_RULES_DST}"

        # udevd keeps its parsed rules in memory; reload so it sees the file.
        log "Reloading udev rules"
        sudo udevadm control --reload

        # Rules run only on device events. Replay a "change" event for the
        # USB and hidraw devices already plugged in, so a connected keyboard
        # gets its permissions without a replug.
        sudo udevadm trigger --subsystem-match=usb --subsystem-match=hidraw
    fi

    if zsa_user_in_group; then
        log "${USER} is already in group ${NIXFILES_ZSA_GROUP}."
    else
        log "Adding ${USER} to group ${NIXFILES_ZSA_GROUP}"
        sudo usermod --append --groups "${NIXFILES_ZSA_GROUP}" "${USER}"
        warn "Log out and in again: the new group reaches only processes started after that."
    fi

    zsa_udev_rules_installed ||
        die "${NIXFILES_ZSA_RULES_DST} still differs from ${NIXFILES_ZSA_RULES_SRC} after installing it."
}

# Reports the state of every host fix.
# Outputs:
#   Writes explanations to stderr for anything missing.
# Returns:
#   0 when every fix is in place, 1 otherwise.
check_host_fixes() {
    local failed=0

    bwrap_fix_ok || failed=1
    zsa_udev_fix_ok || failed=1

    if ((failed > 0)); then
        return 1
    fi

    log "All host fixes are in place."
}

# Applies every host fix. Each one checks first and skips itself when already
# in place, so this is safe to run again.
# Outputs:
#   Writes progress to stdout.
# Returns:
#   0 when every fix is in place afterwards; otherwise calls die and does not
#   return.
apply_host_fixes() {
    apply_bwrap_profile
    apply_zsa_udev_rules
}
