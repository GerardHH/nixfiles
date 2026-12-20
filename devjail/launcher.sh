#!/usr/bin/env bash
#
# devjail: starts the box of the project around the current directory, or
# joins it when it runs already, and opens a login shell in it. A first,
# simple version of "The launcher" in devjail/README.md: no proxy, no seccomp
# profile of our own and no project settings yet, so the box has the rootless
# default network and podman's own seccomp profile.
#
# Usage:
#   devjail [--help]
#
#   Run it on the host, in a git checkout. The checkout is mounted at the same
#   path in the box, and the shell starts in the current directory. A second
#   devjail in the same checkout (another tmux pane) joins the same box. The
#   box stops when its last devjail shell exits; what it added to /nix goes
#   with it, its home volume stays.
#
# Settings:
#   ~/.config/devjail/settings.json (or under $XDG_CONFIG_HOME), as the host's
#   Home Manager module writes it:
#     nixImage     - flake installable of the profile's /nix image, made with
#                    lib.mkNixImage, e.g. "/home/me/dotfiles#nix-image-rust".
#                    Required.
#     defaultImage - image for a project without .devcontainer/devcontainer.json.
#     refusePaths  - checkouts at or below these paths never get a box, e.g.
#                    work's, which may not go to the box's agent. A leading ~
#                    is the home directory.
#     memoryLimit  - the box's memory, in podman's format ("16g"), with no
#                    swap on top. Without it, the host's memory but
#                    hostMemoryReserveGiB.
#     hostMemoryReserveGiB - what a box leaves the host, without memoryLimit;
#                    6 when it's missing.
#
# State:
#   ${XDG_STATE_HOME:-~/.local/state}/devjail/checkouts lists every checkout
#   that has had a box, one path a line, for host-shell.bash, which keeps the
#   host's git from finding a repository a box planted there. Never pruned.
#
# Environment:
#   DEVJAIL_NIX_IMAGE - overrides nixImage, to try another profile.
#
# Returns:
#   The exit status of the shell in the box; 1 when the launcher refuses or
#   fails before that, 2 on wrong usage.

# The commands for the box are in single quotes on purpose: they expand in the
# box, not here.
# shellcheck disable=SC2016
set -o errexit -o nounset -o pipefail

usage() {
    sed --quiet '/^# Usage:/,/^# Settings:/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//'
}

case "${1:-}" in
"") ;;
--help | -h)
    usage
    exit 0
    ;;
*)
    usage >&2
    exit 2
    ;;
esac

# Progress for me, on stderr, so it never mixes with what the shell prints.
say() {
    printf 'devjail: %s\n' "$1" >&2
}

die() {
    say "$1"
    exit 1
}

command -v podman >/dev/null || die "podman is missing; devjail uses the host's own"
command -v nix >/dev/null || die "nix is missing; devjail builds the box's /nix image with the host's own"

# The host's nix with what flakes need, whatever its nix.conf says.
nix_command=(nix --extra-experimental-features 'nix-command flakes')

# --- Settings ---------------------------------------------------------------

settings_file="${XDG_CONFIG_HOME:-${HOME}/.config}/devjail/settings.json"
if [[ -f ${settings_file} ]]; then
    jq --exit-status 'type == "object"' "${settings_file}" >/dev/null ||
        die "${settings_file} isn't a JSON object"
else
    settings_file=""
fi

# One string setting, empty when it's missing (or there's no settings file).
setting() {
    local setting_name="$1"
    [[ -n ${settings_file} ]] || return 0
    jq --raw-output --arg setting_name "${setting_name}" '.[$setting_name] // empty' "${settings_file}"
}

nix_image_installable="${DEVJAIL_NIX_IMAGE:-$(setting nixImage)}"
[[ -n ${nix_image_installable} ]] ||
    die "no /nix image: set nixImage in ${settings_file:-~/.config/devjail/settings.json}, or DEVJAIL_NIX_IMAGE"
default_base_image="$(setting defaultImage)"
default_base_image="${default_base_image:-docker.io/library/ubuntu:24.04}"

# A Rust build or rust-analyzer can take all of the host's memory; at the
# limit the kernel kills in the box, not on the host. By default the box gets
# all but a reserve for the host's desktop, browser and terminals, as a
# build that runs out of memory fails, and a share such as half can be too
# little. A fixed reserve, not a share, so it fits laptops of any size.
# The reserve isn't kept free for the host: what the host takes beyond it
# while the box is at its limit goes to swap, while the box itself gets none.
memory_limit="$(setting memoryLimit)"
if [[ -z ${memory_limit} ]]; then
    host_memory_reserve_gib="$(setting hostMemoryReserveGiB)"
    host_memory_reserve_gib="${host_memory_reserve_gib:-6}"
    [[ ${host_memory_reserve_gib} =~ ^[0-9]+$ ]] ||
        die "hostMemoryReserveGiB in ${settings_file} isn't a whole number of GiB: ${host_memory_reserve_gib}"
    host_memory_kib="$(sed --quiet 's/^MemTotal: *\([0-9]*\) kB$/\1/p' /proc/meminfo)"
    [[ -n ${host_memory_kib} ]] || die "can't read the host's memory from /proc/meminfo; set memoryLimit"
    box_memory_kib="$((host_memory_kib - host_memory_reserve_gib * 1024 * 1024))"
    # Under 2 GiB a box can't even run rust-analyzer: a reserve that big is a
    # mistake to point out, not a box to start.
    ((box_memory_kib >= 2 * 1024 * 1024)) ||
        die "the host has $((host_memory_kib / 1024 / 1024)) GiB; a reserve of ${host_memory_reserve_gib} GiB leaves a box under 2 GiB. Set memoryLimit or a smaller hostMemoryReserveGiB"
    memory_limit="${box_memory_kib}k"
fi

# --- The project ------------------------------------------------------------

# The checkout's real path, so a symlink can't hide a refused folder behind
# another name ("Project settings" in devjail/README.md). No bare repository
# found by discovery: one a box planted would make its folder the project.
project_root="$(git -c safe.bareRepository=explicit rev-parse --show-toplevel 2>/dev/null)" ||
    die "not in a git checkout; devjail runs a box per checkout"
project_root="$(realpath "${project_root}")"
# The list of checkouts below has one path a line.
[[ ${project_root} != *$'\n'* ]] || die "the checkout's path has a newline in it, which devjail can't list"
home_directory="$(realpath "${HOME}")"
case "${project_root}" in
/ | "${home_directory}") die "won't mount ${project_root} into a box: run it in a project's checkout" ;;
*) ;;
esac

if [[ -n ${settings_file} ]]; then
    while IFS= read -r refused_path; do
        [[ -n ${refused_path} ]] || continue
        refused_path="${refused_path/#\~/${HOME}}"
        # A refused path that doesn't exist (yet) still counts, as written.
        refused_path="$(realpath --canonicalize-missing "${refused_path}")"
        if [[ ${project_root} == "${refused_path}" || ${project_root} == "${refused_path}/"* ]]; then
            die "${project_root} is under ${refused_path}, which ${settings_file} refuses (refusePaths)"
        fi
    done < <(jq --raw-output '.refusePaths // [] | .[]' "${settings_file}")
fi

# --- git ----------------------------------------------------------------------
# What keeps the box from making the host's git run something ("git in a
# shared checkout" in devjail/README.md). Checked at every start and join, as
# the host's git may have changed things in between.

git_directory="${project_root}/.git"
[[ -d ${git_directory} && ! -L ${git_directory} ]] ||
    die "${git_directory} isn't a folder (a worktree or submodule?): devjail needs a checkout's own .git"

# .git/config: immutable on the host, as a mount on it doesn't hold.
git_config="${git_directory}/config"
config_attributes="$(lsattr "${git_config}" 2>/dev/null)" ||
    die "can't read the attributes of ${git_config} (lsattr); devjail needs the immutable flag on it"
config_attributes="${config_attributes%% *}"
if [[ ${config_attributes} != *i* ]]; then
    die "$(printf '%s\n' \
        "${git_config} isn't immutable, so the box could set what the host's git runs." \
        "Set the flag once (host commands that write the config then fail until 'sudo chattr -i'):" \
        "  sudo chattr +i ${git_config}")"
fi

# core.hooksPath into the project would run hooks the box can write. Read
# with git config, which runs nothing from the config.
hooks_path="$(git -C "${project_root}" config --get core.hooksPath || true)"
if [[ -n ${hooks_path} ]]; then
    hooks_path="${hooks_path/#\~/${HOME}}"
    [[ ${hooks_path} == /* ]] || hooks_path="${project_root}/${hooks_path}"
    hooks_path="$(realpath --canonicalize-missing "${hooks_path}")"
    if [[ ${hooks_path} == "${project_root}" || ${hooks_path} == "${project_root}/"* ]]; then
        die "core.hooksPath points into the project (${hooks_path}), where the box could write hooks"
    fi
fi

# .git/hooks, .git/info and .git/commondir are mounted read-only, and a mount
# needs something to land on. A commondir holding "." changes nothing for git
# on the host (tested 2026-12-18); any other content points git elsewhere.
# info/ holds exclude, which could hide a planted file from git status, and
# attributes and grafts, which change what a diff or the log shows.
mkdir --parents "${git_directory}/hooks" "${git_directory}/info"
commondir_file="${git_directory}/commondir"
if [[ -e ${commondir_file} ]]; then
    [[ "$(cat "${commondir_file}")" == "." ]] ||
        die "${commondir_file} points git at $(cat "${commondir_file}"), not the checkout's own .git"
else
    printf '.\n' >"${commondir_file}"
fi

# What a box may have left in the checkout for the host, warned about at a
# start, at a join and when the last shell leaves, as the box can plant it at
# any time. Warned about, not refused: either may be my own doing.
# - A repository further down, whose config the host's git runs when it works
#   there: a .git (folder or file) other than the checkout's own, or a bare
#   layout (HEAD beside objects/ and refs/), which git finds without a .git.
#   host-shell.bash keeps a host shell's git from finding either.
# - Index entries marked skip-worktree or assume-unchanged: git status and
#   git diff leave their changes out, so I'd review without them, and a
#   switch of nixfiles builds them all the same. The marks live in the index,
#   which the box writes when it stages. git ls-files on the host runs
#   nothing, as the checkout's config is immutable.
warn_about_checkout() {
    local found_path planted_repositories=() hidden_entries
    # find prints each .git, and the folder of each file named HEAD, which
    # the loop checks for objects/ and refs/ beside it: find's own -execdir
    # refuses a PATH with a relative entry, and its error would go unseen. The
    # first five are enough to go and look.
    while IFS= read -r found_path; do
        case "${found_path}" in
        "git "*) planted_repositories+=("${found_path#git }") ;;
        "head "*)
            found_path="${found_path#head }"
            if [[ -d ${found_path}/objects && -d ${found_path}/refs ]]; then
                planted_repositories+=("${found_path}")
            fi
            ;;
        *) ;;
        esac
        ((${#planted_repositories[@]} < 5)) || break
    done < <(find "${project_root}" -path "${git_directory}" -prune \
        -o -name .git -printf 'git %p\n' -prune \
        -o -type f -name HEAD -printf 'head %h\n' 2>/dev/null)
    if ((${#planted_repositories[@]} > 0)); then
        say "warning: repositories further down, whose config the host's git runs there:"
        printf '  %s\n' "${planted_repositories[@]}" >&2
    fi
    # `|| true`: head closing the pipe early ends grep with SIGPIPE, and grep
    # finding nothing exits 1, either of which pipefail would turn into an
    # exit.
    hidden_entries="$(git -C "${project_root}" ls-files -v 2>/dev/null | grep '^[a-zS] ' | head --lines 5 || true)"
    if [[ -n ${hidden_entries} ]]; then
        say "warning: files whose changes git status and git diff leave out (skip-worktree S, assume-unchanged lowercase):"
        # One line each: the entries come as one string of several lines.
        local hidden_entry_lines
        mapfile -t hidden_entry_lines <<<"${hidden_entries}"
        printf '  %s\n' "${hidden_entry_lines[@]}" >&2
        say "  list them all with: git ls-files -v | grep '^[a-zS] '"
    fi
}
warn_about_checkout

# Listed before any box sees the checkout, for host-shell.bash.
checkouts_file="${XDG_STATE_HOME:-${HOME}/.local/state}/devjail/checkouts"
mkdir --parents "${checkouts_file%/*}"
if ! grep --quiet --fixed-strings --line-regexp -- "${project_root}" "${checkouts_file}" 2>/dev/null; then
    printf '%s\n' "${project_root}" >>"${checkouts_file}"
fi

# --- The box ------------------------------------------------------------------

# A name fixed by the project's path, so a second pane finds the same box: the
# folder's name to read, a hash of the full path to tell apart two checkouts
# of the same name.
# printf, not basename: tr would turn basename's newline into a dash too.
project_name="$(printf '%s' "${project_root##*/}" | tr --complement 'a-zA-Z0-9_.-' '-')"
path_hash="$(printf '%s' "${project_root}" | sha256sum | cut --characters 1-8)"
box_name="devjail-${project_name}-${path_hash}"
home_volume="${box_name}-home"

# The shell to open, also when joining: in the current directory when that's in
# the project (mounted at the same path), else at the project's root. argv[0]
# marks it, so the last one out can tell whether others are still in.
shell_marker="devjail-shell"
current_directory="$(realpath "${PWD}")"
if [[ ${current_directory} == "${project_root}" || ${current_directory} == "${project_root}/"* ]]; then
    shell_directory="${current_directory}"
else
    shell_directory="${project_root}"
fi

# Opens the login shell, and when it was the last devjail shell in the box,
# stops the box (which --rm then removes). Returns the shell's status.
open_shell() {
    local shell_status=0
    podman exec \
        --interactive \
        --tty \
        --workdir "${shell_directory}" \
        --env "TERM=${TERM:-xterm-256color}" \
        "${box_name}" \
        bash -c 'exec -a "$1" bash --login' bash "${shell_marker}" || shell_status=$?
    local shells_left
    shells_left="$(podman top "${box_name}" args 2>/dev/null | grep --count "^${shell_marker}" || true)"
    if [[ ${shells_left} == 0 ]]; then
        say "last shell out; stopping ${box_name}"
        podman stop --time 2 "${box_name}" >/dev/null 2>&1 || true
        warn_about_checkout
    fi
    return "${shell_status}"
}

if [[ "$(podman container inspect --format '{{.State.Running}}' "${box_name}" 2>/dev/null || true)" == true ]]; then
    say "joining ${box_name}"
    open_shell
    exit
fi
# One that stopped without --rm removing it, e.g. after a crash.
podman rm --force "${box_name}" >/dev/null 2>&1 || true

# --- The project's image ------------------------------------------------------
# Only image and containerEnv from devcontainer.json, nothing that would run
# on the host or widen the box ("Starting a box" in devjail/README.md).

devcontainer_file="${project_root}/.devcontainer/devcontainer.json"
container_env_arguments=()
if [[ -f ${devcontainer_file} ]]; then
    # The format allows comments (JSONC), which jq refuses; refused here too,
    # rather than stripped by a parser of our own.
    jq empty "${devcontainer_file}" 2>/dev/null ||
        die "${devcontainer_file} isn't plain JSON (comments or trailing commas?), which devjail reads with jq"
    base_image="$(jq --raw-output '.image // empty' "${devcontainer_file}")"
    [[ -n ${base_image} ]] ||
        die "${devcontainer_file} has no image; devjail doesn't build Dockerfiles yet"
    while IFS= read -r environment_entry; do
        container_env_arguments+=(--env "${environment_entry}")
    done < <(jq --raw-output '.containerEnv // {} | to_entries[] | "\(.key)=\(.value)"' "${devcontainer_file}")
    if jq --exit-status 'has("postCreateCommand")' "${devcontainer_file}" >/dev/null; then
        say "warning: postCreateCommand isn't run yet; run it in the box by hand if the project needs it"
    fi
else
    base_image="${default_base_image}"
fi

# --- The /nix image -----------------------------------------------------------
# Its tag evaluates without a build, so the build and the load (most of a
# minute) happen only after a change to the profile.

say "evaluating ${nix_image_installable}"
image_name="$("${nix_command[@]}" eval --raw "${nix_image_installable}.imageName")" ||
    die "evaluating ${nix_image_installable} failed; is it made with lib.mkNixImage?"
image_tag="$("${nix_command[@]}" eval --raw "${nix_image_installable}.imageTag")" ||
    die "evaluating ${nix_image_installable} failed; is it made with lib.mkNixImage?"
nix_image="localhost/${image_name}:${image_tag}"
if ! podman image exists "${nix_image}"; then
    say "building and loading ${nix_image} (once per change to the profile)"
    image_stream="$("${nix_command[@]}" build --no-link --print-out-paths "${nix_image_installable}")" ||
        die "building ${nix_image_installable} failed"
    "${image_stream}" | podman load >/dev/null || die "loading ${nix_image} into podman failed"
    podman image exists "${nix_image}" || die "loading the stream of ${nix_image_installable} didn't give ${nix_image}"
fi

# What the box needs to know about the profile, from the image's labels.
image_label() {
    local label_name="$1"
    local label_value
    label_value="$(podman image inspect --format "{{index .Labels \"${label_name}\"}}" "${nix_image}")"
    [[ -n ${label_value} && ${label_value} != "<no value>" ]] ||
        die "${nix_image} lacks the label ${label_name}; was it made with lib.mkNixImage?"
    printf '%s\n' "${label_value}"
}
box_user="$(image_label devjail.user)"
box_home="$(image_label devjail.home)"
activation_package="$(image_label devjail.activation-package)"
nix_package="$(image_label devjail.nix)"

# --- Start ----------------------------------------------------------------------

say "starting ${box_name} on ${base_image}"
# --user with the host's uid, which keep-id alone doesn't give; USER and HOME
# as the profile's, with the home volume there, whatever the base image calls
# uid 1000 (docs/devjail.md, "The first Rust box"). The checkout at its host
# path, .git as a mount of its own so it can't be renamed away, hooks and
# commondir read-only. NIX_REMOTE=local keeps nix on the image's store.
# GIT_CONFIG_* stops a branch from recording an upstream, a config write the
# immutable .git/config refuses. sleep keeps the box up between shells.
# The home volume is mounted with nocopy: podman otherwise copies what the
# base image has at that path into a new volume, and Ubuntu's image has its
# skeleton files in /home/ubuntu, whose .bashrc then blocks activate (it won't
# overwrite a file it doesn't own). -v, as that's where podman documents it.
# The memory limit with swap the same, so no swap on top; pids at podman's own
# default, set here so it doesn't depend on containers.conf. --no-hosts leaves
# the host's name out of /etc/hosts, and host.containers.internal with it: the
# host's addresses still answer, until the proxy (step 6).
podman run \
    --detach \
    --rm \
    --name "${box_name}" \
    --hostname "${box_name}" \
    --userns keep-id \
    --user "$(id --user):$(id --group)" \
    --cap-drop all \
    --security-opt no-new-privileges \
    --memory "${memory_limit}" \
    --memory-swap "${memory_limit}" \
    --pids-limit 2048 \
    --no-hosts \
    --mount "type=image,source=${nix_image},destination=/nix,subpath=/nix,rw=true" \
    --volume "${home_volume}:${box_home}:nocopy" \
    --mount "type=bind,source=${project_root},target=${project_root}" \
    --mount "type=bind,source=${git_directory},target=${git_directory}" \
    --mount "type=bind,source=${git_directory}/hooks,target=${git_directory}/hooks,readonly=true" \
    --mount "type=bind,source=${git_directory}/info,target=${git_directory}/info,readonly=true" \
    --mount "type=bind,source=${commondir_file},target=${commondir_file},readonly=true" \
    --env "USER=${box_user}" \
    --env "HOME=${box_home}" \
    --env NIX_REMOTE=local \
    --env GIT_CONFIG_COUNT=1 \
    --env GIT_CONFIG_KEY_0=branch.autoSetupMerge \
    --env GIT_CONFIG_VALUE_0=false \
    "${container_env_arguments[@]}" \
    --workdir "${project_root}" \
    --entrypoint sleep \
    "${base_image}" \
    infinity >/dev/null || die "podman run failed for ${box_name}"

# From here on a failure stops the box: a box set up wrong is the easiest one
# to get out of.
stop_box() {
    podman stop --time 0 "${box_name}" >/dev/null 2>&1 || true
}

in_box() {
    local box_command="$1"
    shift
    podman exec "${box_name}" bash -c "${box_command}" bash "$@"
}

# activate calls nix-env and nix-build from PATH: the image's nix. Every
# start, as the user environment it builds went with the last box's /nix.
# Its output goes to a log, shown only when it fails: Home Manager says there
# what stood in its way.
activate_log="$(mktemp --tmpdir devjail-activate.XXXXXX)"
if ! in_box 'PATH="$1/bin:${PATH}" "$2/activate"' "${nix_package}" "${activation_package}" >"${activate_log}" 2>&1; then
    stop_box
    say "activate failed in the box; stopped it. The end of its output:"
    tail --lines 20 "${activate_log}" | sed 's/^/  /' >&2
    say "full log: ${activate_log}"
    exit 1
fi
rm --force "${activate_log}"

# --- Self-check -----------------------------------------------------------------
# Inside the new box: that what the launcher set up holds.

self_check_failures=()
box_uid="$(in_box 'id --user')"
store_owner="$(in_box 'stat --format "%u" /nix/store /nix/var/nix/db/db.sqlite | sort --unique | tr "\n" " "')"
[[ ${store_owner} == "${box_uid} " ]] ||
    self_check_failures+=("the box's user (uid ${box_uid}) doesn't own /nix/store and its database (owners ${store_owner})")
for protected_path in "${git_config}" "${git_directory}/hooks" "${git_directory}/info" "${commondir_file}"; do
    if in_box 'test -w "$1"' "${protected_path}"; then
        self_check_failures+=("${protected_path} is writable in the box")
    fi
done
for socket_path in /var/run/docker.sock /run/docker.sock /run/podman/podman.sock "/run/user/$(id --user)/podman/podman.sock"; do
    if in_box 'test -e "$1"' "${socket_path}"; then
        self_check_failures+=("${socket_path} is in the box")
    fi
done
if ((${#self_check_failures[@]} > 0)); then
    stop_box
    say "self-check failed; stopped the box:"
    printf '  %s\n' "${self_check_failures[@]}" >&2
    exit 1
fi
# Reported, not refused, until our own seccomp profile denies them (step 5).
if in_box 'unshare --user true' >/dev/null 2>&1; then
    say "note: user namespaces work in the box (podman's seccomp profile; ours comes in step 5)"
fi

open_shell
