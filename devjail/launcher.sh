#!/usr/bin/env bash
#
# devjail: starts the box of the project around the current directory, or
# joins it when it runs already, and opens a login shell in it. A first,
# simple version of "The launcher" in devjail/README.md: no proxy, no seccomp
# profile of devjail's own and no project settings yet, so the box has the
# rootless default network and podman's own seccomp profile.
#
# Usage:
#   devjail [--help]
#   devjail -- <command> [argument…]
#   devjail lock [checkout]
#   devjail unlock [checkout]
#   devjail remove [--yes] <checkout>
#   devjail init bash
#   devjail push [--remote <name>] [checkout]
#   devjail popup <tmux client> <tmux pane>
#
#   Run it on the host, in a git checkout. The checkout is mounted at the same
#   path in the box, and the shell starts in the current directory. A second
#   devjail in the same checkout (another tmux pane) joins the same box. The
#   box stops when its last devjail shell exits, or its pane closes; what it
#   added to /nix goes with it, its home volume stays.
#
#   -- <command> [argument…]: runs the command in the box instead of a
#   shell, in a login shell's environment (the profile's PATH) and the
#   current directory, joining the box or starting it as above. It counts as
#   a devjail shell: the box doesn't stop under it, and stops when it's the
#   last out. It gets a terminal only when stdin and stdout are both one, so
#   a script can pipe into it and read its output.
#
#   lock: makes the checkout's .git/config immutable (sudo chattr +i), which
#   devjail needs before it starts a box there. The checkout is the one around
#   the current directory, or the folder given.
#
#   unlock: takes the flag off again (sudo chattr -i), for a change to the
#   config on the host, such as `git remote add`. Refused while the checkout's
#   box runs, as the box could then write the config too; devjail starts no
#   box there until the next lock.
#
#   remove: deletes a checkout that has had a box, after showing what it
#   holds and asking: takes the flag off, removes the box's home volume, the
#   checkout's line in the checkouts list (see State), and the folder. The
#   folder is always named, never taken from the current directory; one that
#   is half removed already (only its immutable .git/config left) works too.
#   Refused while the checkout's box runs. --yes skips the question, for a
#   script without a terminal to answer from; what would be lost is still
#   shown, and the refusals stay.
#
#   init bash: prints the guard for the host's bash, for ~/.bashrc to run
#   with `eval "$(devjail init bash)"` after the prompt's own setup. In a
#   checkout that has had a box, it keeps git from finding a repository the
#   box planted there, from going into submodules and from running hooks
#   (host-shell.bash says how).
#
#   push: fetches, shows the commits the checkout's branch would push, and
#   pushes them on the answer p, on the host with the user's keys. The branch
#   is the one checked out, the remote origin (or the only one in
#   .git/config, or --remote). A branch rewritten by an amend or a rebase also
#   shows what the remote's branch loses, and is pushed only with P (a force
#   push, with a lease), with a warning on the remote's default branch. Never
#   into submodules, without hooks, and without Git LFS (refused for now). The
#   checkout is the one around the current directory, or the folder given.
#
#   popup: for a key in the host's tmux, e.g.
#     bind -n M-g run-shell -b 'devjail popup "#{client_name}" "#{pane_id}"'
#   In a pane where devjail runs a box, it opens a popup with devjail push for
#   that box's checkout; elsewhere it says there's none.
#
# Settings:
#   ~/.config/devjail/settings.json (or under $XDG_CONFIG_HOME), as the host's
#   Home Manager module writes it:
#     nixImage     - flake installable of the profile's /nix image, made with
#                    lib.mkNixImage, e.g. "/home/user/dotfiles#nix-image-rust".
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
#   host's git from finding a repository a box planted there. Pruned only by
#   devjail remove, as what a box planted stays while the folder does.
#   exit-watch.log, beside it, says what the exit watch did for a launcher
#   that ended during a shell (a closed pane, a kill), as the pane is gone.
#
# Environment:
#   DEVJAIL_NIX_IMAGE - overrides nixImage, to try another profile.
#
# Returns:
#   The exit status of the shell in the box, or of the command after --; 1
#   when the launcher refuses or fails before that, 2 on wrong usage.

# The commands for the box are in single quotes on purpose: they expand in the
# box, not here.
# shellcheck disable=SC2016
set -o errexit -o nounset -o pipefail

usage() {
    sed --quiet '/^# Usage:/,/^# Settings:/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//'
}

# Progress for the user, on stderr, so it never mixes with what the shell prints.
# A write that fails is let go: after a closed tmux pane, stderr is a hung-up
# terminal (writes fail, tried 2026-12-24 under script(1)), and a failed say
# under errexit would end the launcher wherever it says something. on_exit
# turns errexit off for itself as well, for the writes that aren't say's.
say() {
    printf 'devjail: %s\n' "$1" >&2 || true
}

die() {
    say "$1"
    exit 1
}

# --- On exit --------------------------------------------------------------------
# One EXIT trap for the whole launcher, set here, once: bash runs it on a
# normal exit and on die, and also when Ctrl+C, SIGTERM or the SIGHUP of a
# closed or respawned tmux pane ends the launcher (tested 2026-12-22), where
# the code after the signal never runs. Another trap would replace it, so what
# needs undoing goes in these variables instead, and each step undoes only
# what was done. Leaving the box after a shell isn't the trap's: a closed pane
# can kill the launcher before or during it, so a watcher does that
# (start_exit_watch).

# True while the pane carries the checkout (mark_pane).
pane_marked=false
# A box this launcher started that has had no shell yet. Stopped half set up,
# before activate or the self-check passed, it would be joined by the next
# devjail, which runs neither.
unfinished_box=""
# activate's log while it's only scratch.
scratch_activate_log=""

# argv[0] of every devjail shell in a box carries the marker, so the last one
# out can tell whether others are still in. This launcher's own shell adds a
# token of its own ($$ is unique among the host's running launchers,
# SRANDOM against a pid used again), so after a closed pane the launcher can
# find the shell it left behind in the box and end it.
shell_marker="devjail-shell"
own_shell_name="${shell_marker}:$$.${SRANDOM}"

on_exit() {
    # Every step runs, whatever the one before did: errexit would end the
    # trap at the first failure, before what comes after it.
    set +o errexit
    unmark_pane
    if [[ -n ${unfinished_box} ]]; then
        podman stop --time 0 "${unfinished_box}" >/dev/null 2>&1 || true
    fi
    if [[ -n ${scratch_activate_log} ]]; then
        rm --force "${scratch_activate_log}"
    fi
}
trap on_exit EXIT

# Marks the tmux pane the launcher runs in with the checkout while a shell of
# the box runs there: devjail popup, the host's key for pushing, reads it. Only
# the host's tmux sets it; the box has no way to the tmux server. Outside tmux
# it does nothing.
mark_pane() {
    [[ -n ${TMUX:-} && -n ${TMUX_PANE:-} ]] || return 0
    command -v tmux >/dev/null || return 0
    if tmux set-option -p -t "${TMUX_PANE}" @devjail_checkout "${project_root}" 2>/dev/null; then
        pane_marked=true
    fi
}
# Also from on_exit, so a host shell left in the pane after Ctrl+C or a
# failure doesn't offer a push.
unmark_pane() {
    [[ ${pane_marked} == true ]] || return 0
    tmux set-option -p -u -t "${TMUX_PANE}" @devjail_checkout 2>/dev/null || true
    pane_marked=false
}

# Lists the devjail shells in the box: sets own_shell_pid and own_shell_group
# for this launcher's own shell (empty when it's gone), and
# other_shells_count for the rest. podman top looks from the box's pid
# namespace, so the ids are the box's, for a kill there. A subshell bash
# forks shows its parent's argv[0], so of two with this launcher's name the
# one leading its process group is the shell. Returns 1 when podman can't
# list the box.
list_box_shells() {
    local process_listing process_id process_group process_argv0
    own_shell_pid=""
    own_shell_group=""
    other_shells_count=0
    process_listing="$(podman top "${box_name}" pid pgid args 2>/dev/null)" || return 1
    while read -r process_id process_group process_argv0 _; do
        [[ ${process_argv0} == "${shell_marker}"* ]] || continue
        if [[ ${process_argv0} != "${own_shell_name}" ]]; then
            other_shells_count=$((other_shells_count + 1))
        elif [[ -z ${own_shell_pid} || ${process_id} == "${process_group}" ]]; then
            own_shell_pid="${process_id}"
            own_shell_group="${process_group}"
        fi
    done <<<"${process_listing}"
}

# Sends a signal to this launcher's own shell in the box, to its whole
# process group when the shell leads one, as it does with a terminal: a
# command after -- runs in that group, and an interactive bash passes a
# SIGHUP on to its jobs. kill is bash's own, so the box needs nothing more.
signal_own_shell() {
    local signal_name="$1"
    local signal_target="${own_shell_pid}"
    [[ ${own_shell_group} != "${own_shell_pid}" ]] || signal_target="-${own_shell_pid}"
    podman exec "${box_name}" bash -c 'kill -s "$1" -- "$2"' bash "${signal_name}" "${signal_target}" >/dev/null 2>&1 || true
}

# Leaves the box: stops it (which --rm then removes) when no other devjail
# shell is in it, and scans the checkout once more. Else it ends this
# launcher's own shell, should that still run: after a closed pane it does,
# as conmon holds its terminal in the box, and it would keep the box up for
# good. A SIGHUP, as from a closed terminal, then a SIGKILL when it's still
# there some 2 s later. Then counted again, so a shell that left meanwhile
# in another pane, whose launcher still saw this one, doesn't leave the box
# up with nobody in it. After each shell, by the launcher, or by the exit
# watch when the launcher ended during one.
stop_if_last_out() {
    local listing_round hangup_sent=false
    for listing_round in {1..20}; do
        if ! list_box_shells; then
            # Never a stop on a guess: a box podman can't list may still
            # have shells in it.
            if box_is_running; then
                say "can't list the shells in ${box_name}; leaving it running"
            else
                warn_about_checkout
            fi
            return 0
        fi
        if ((other_shells_count == 0)); then
            say "last shell out; stopping ${box_name}"
            podman stop --time 2 "${box_name}" >/dev/null 2>&1 || true
            warn_about_checkout
            return 0
        fi
        [[ -n ${own_shell_pid} ]] || return 0
        if [[ ${hangup_sent} == false ]]; then
            signal_own_shell HUP
            hangup_sent=true
        elif ((listing_round == 11)); then
            signal_own_shell KILL
        fi
        sleep 0.2
    done
    say "the shell this launcher left in ${box_name} doesn't end, so the box stays up"
}

# The exit watch, still in "On exit", so the test takes it along: leaving
# the box for a launcher that ended during a shell without doing it
# itself. A closed tmux pane hangs up the launcher, and a moment later the
# host's bash in the pane passes the SIGHUP on to the launcher's whole process
# group. That second one kills the launcher before or during its EXIT trap,
# so the trap can't be what stops the box: 5 times in 8 the trap didn't even
# start, and a trap that ignored further signals got no further (tried
# 2026-12-24, a stand-in run by an interactive bash under script(1)).
#
# So a watcher, a subshell of the launcher, holds the read end of a pipe whose
# write end only the launcher keeps open. It ignores the pane's signals, and
# its children inherit that. When the launcher ends, however it ends (SIGKILL
# too), the pipe closes. If the launcher said "done" first, its own
# stop_if_last_out ran and the watcher just ends. Otherwise the watcher runs
# stop_if_last_out for it. The stand-in's watcher did so in 6 hangups of 6,
# and on a SIGKILL.

# Where the watcher's words go, as the pane they'd go to is closed. Only a
# launcher that ended without leaving the box writes there. Set at start, so
# the test can point it elsewhere.
exit_watch_log="${XDG_STATE_HOME:-${HOME}/.local/state}/devjail/exit-watch.log"
# The launcher's end of the pipe, while a shell runs.
exit_watch_fd=""

watch_launcher() {
    trap '' HUP INT TERM
    set +o errexit
    local watch_line=""
    read -r watch_line || true
    [[ ${watch_line} != "done" ]] || return 0
    {
        printf '%s %s: the launcher ended during a shell; leaving the box for it\n' \
            "$(date --iso-8601=seconds)" "${box_name}"
        stop_if_last_out
        printf '%s %s: watch done\n' "$(date --iso-8601=seconds)" "${box_name}"
    } >>"${exit_watch_log}" 2>&1
}

# Right before the shell: from here on, the box is left when the launcher
# ends, however it ends. Its own output goes to /dev/null, so it holds no
# terminal and nothing keeps the pane open.
start_exit_watch() {
    mkdir --parents "${exit_watch_log%/*}"
    exec {exit_watch_fd}> >(watch_launcher >/dev/null 2>&1)
}

# Once the launcher has left the box itself: the watcher can go.
finish_exit_watch() {
    [[ -n ${exit_watch_fd} ]] || return 0
    printf 'done\n' 1>&"${exit_watch_fd}" 2>/dev/null || true
    exec {exit_watch_fd}>&-
    exit_watch_fd=""
}

# --- Shared by the start and the subcommands --------------------------------

checkouts_file="${XDG_STATE_HOME:-${HOME}/.local/state}/devjail/checkouts"

# This script, for the popup to run again.
launcher_path="$(realpath "${BASH_SOURCE[0]}")"

# The guard init prints. launcher.nix puts its store path in place of the
# placeholder; run from the devjail folder itself (tests, trying a change),
# it's the file beside this script.
host_shell_file="@hostShellFile@"
if [[ ${host_shell_file} == "@"*"@" ]]; then
    host_shell_file="$(dirname "${BASH_SOURCE[0]}")/host-shell.bash"
fi

# Sets box_name and home_volume for a checkout's real path: fixed by the
# path, so a second pane finds the same box, and remove the same volume. The
# folder's name to read, a hash of the full path to tell apart two checkouts
# of the same name. printf, not basename: tr would turn basename's newline
# into a dash too.
name_box() {
    local checkout_root="$1"
    local project_name path_hash
    project_name="$(printf '%s' "${checkout_root##*/}" | tr --complement 'a-zA-Z0-9_.-' '-')"
    path_hash="$(printf '%s' "${checkout_root}" | sha256sum | cut --characters 1-8)"
    box_name="devjail-${project_name}-${path_hash}"
    home_volume="${box_name}-home"
}

box_is_running() {
    [[ "$(podman container inspect --format '{{.State.Running}}' "${box_name}" 2>/dev/null || true)" == true ]]
}

# Copies stdin to stderr, each line indented under the say line before it.
indent_lines() {
    local input_line
    while IFS= read -r input_line; do
        printf '    %s\n' "${input_line}" >&2
    done
}

# True when the file has the immutable flag. lsattr needs no root.
is_immutable() {
    local file_path="$1"
    local file_attributes
    file_attributes="$(lsattr "${file_path}" 2>/dev/null)" ||
        die "can't read the attributes of ${file_path} (lsattr)"
    file_attributes="${file_attributes%% *}"
    [[ ${file_attributes} == *i* ]]
}

# Runs chattr as root. chattr by its path: sudo's secure_path wouldn't find
# the one on devjail's PATH, and the host's may not be there.
chattr_as_root() {
    command -v sudo >/dev/null || die "sudo is missing; changing the immutable flag needs root"
    sudo "$(command -v chattr)" "$@"
}

# The checkout lock and unlock work on: the folder given, else the checkout
# around the current directory, by its real path either way.
# safe.bareRepository: a bare layout a box planted can't pass for the
# checkout.
resolve_checkout() {
    local given_folder="${1:-}"
    local checkout_root
    if [[ -n ${given_folder} ]]; then
        checkout_root="$(realpath "${given_folder}")" || die "no such folder: ${given_folder}"
    else
        checkout_root="$(git -c safe.bareRepository=explicit rev-parse --show-toplevel 2>/dev/null)" ||
            die "not in a git checkout; name the checkout's folder"
        checkout_root="$(realpath "${checkout_root}")"
    fi
    [[ -d ${checkout_root}/.git && ! -L ${checkout_root}/.git ]] ||
        die "${checkout_root}/.git isn't a folder: not a checkout devjail could have used"
    printf '%s\n' "${checkout_root}"
}

lock_checkout() {
    local checkout_root git_config
    checkout_root="$(resolve_checkout "${1:-}")"
    git_config="${checkout_root}/.git/config"
    [[ -f ${git_config} && ! -L ${git_config} ]] || die "${git_config} isn't a file"
    if is_immutable "${git_config}"; then
        say "${git_config} is immutable already"
        return 0
    fi
    say "making ${git_config} immutable (sudo chattr +i)"
    chattr_as_root +i "${git_config}"
    is_immutable "${git_config}" || die "chattr ran, but ${git_config} isn't immutable"
    say "locked; host commands that write this config now fail until devjail unlock"
}

unlock_checkout() {
    local checkout_root git_config
    checkout_root="$(resolve_checkout "${1:-}")"
    git_config="${checkout_root}/.git/config"
    if ! is_immutable "${git_config}"; then
        say "${git_config} isn't immutable; nothing to unlock"
        return 0
    fi
    command -v podman >/dev/null || die "podman is missing; devjail needs it to see that no box runs"
    name_box "${checkout_root}"
    if box_is_running; then
        die "${box_name} runs: leave its shells first, as the box could write the config while it's unlocked"
    fi
    say "taking the immutable flag off ${git_config} (sudo chattr -i)"
    chattr_as_root -i "${git_config}"
    say "unlocked; devjail starts no box here until: devjail lock ${checkout_root}"
}

remove_checkout() {
    # --yes only before the folder, and only spelled out: anything else in
    # its place is taken for a folder, and fails as one that isn't there.
    local skip_question=false
    if [[ ${1:-} == --yes ]]; then
        skip_question=true
        shift
    fi
    (($# <= 1)) || die "devjail remove takes one checkout"
    local given_folder="${1:-}"
    [[ -n ${given_folder} ]] || die "devjail remove needs the checkout's folder, never the current one by default"
    local checkout_root git_config home_directory
    checkout_root="$(resolve_checkout "${given_folder}")"
    git_config="${checkout_root}/.git/config"
    home_directory="$(realpath "${HOME}")"
    case "${checkout_root}" in
    / | "${home_directory}") die "won't remove ${checkout_root}" ;;
    *) ;;
    esac
    command -v podman >/dev/null || die "podman is missing; devjail needs it to remove the box's volume"
    name_box "${checkout_root}"
    if box_is_running; then
        die "${box_name} runs: leave its shells first"
    fi

    # What would be lost, from git where the checkout still works: changes not
    # committed, and commits on no remote. git -C at the root finds the
    # checkout's own .git, whose config the box couldn't write.
    say "about to remove ${checkout_root} ($(du --summarize --human-readable "${checkout_root}" 2>/dev/null | cut --fields 1))"
    local uncommitted_changes unpushed_commits
    uncommitted_changes="$(git -C "${checkout_root}" status --short 2>/dev/null | head --lines 10 || true)"
    unpushed_commits="$(git -C "${checkout_root}" log --branches --not --remotes --oneline 2>/dev/null | head --lines 10 || true)"
    if [[ -n ${uncommitted_changes} ]]; then
        say "  changes not committed (the first ten):"
        indent_lines <<<"${uncommitted_changes}"
    fi
    if [[ -n ${unpushed_commits} ]]; then
        say "  commits on no remote (the first ten):"
        indent_lines <<<"${unpushed_commits}"
    fi
    local volume_exists=false
    if podman volume exists "${home_volume}"; then
        volume_exists=true
        say "  and the box's home volume ${home_volume} (agent state, history, caches)"
    fi
    # The question only: the refusals above hold with --yes too.
    if [[ ${skip_question} == false ]]; then
        local answer=""
        # Without a terminal to answer from, read fails and nothing is removed.
        read -r -p "Remove all of that? [y/N] " answer </dev/tty || true
        [[ ${answer} == [yY] ]] || die "nothing removed"
    fi

    if [[ -f ${git_config} ]] && is_immutable "${git_config}"; then
        say "taking the immutable flag off ${git_config} (sudo chattr -i)"
        chattr_as_root -i "${git_config}"
    fi
    if [[ ${volume_exists} == true ]]; then
        podman volume rm "${home_volume}" >/dev/null || die "removing ${home_volume} failed; the checkout is still there"
    fi
    rm --recursive --force -- "${checkout_root}"
    [[ ! -e ${checkout_root} ]] || die "${checkout_root} is still there, in part"
    # Off the list last, once the folder and what a box planted in it are gone.
    if [[ -f ${checkouts_file} ]]; then
        local remaining_checkouts
        remaining_checkouts="$(grep --invert-match --fixed-strings --line-regexp -- "${checkout_root}" "${checkouts_file}" || true)"
        if [[ -n ${remaining_checkouts} ]]; then
            printf '%s\n' "${remaining_checkouts}" >"${checkouts_file}"
        else
            : >"${checkouts_file}"
        fi
    fi
    say "removed ${checkout_root}"
}

# --- Pushing from the host ----------------------------------------------------
# devjail push runs git on the host, with the user's keys, in a checkout whose
# .git the box writes. So it takes nothing the box can fake: the remote's
# state comes from the remote itself (ls-remote), not from refs/remotes;
# replace refs, .mailmap, the commit-graph and bitmaps are off, as they change
# what's shown or walked; it refuses symlinks in .git, alternates and shallow
# files; it pushes the commit it showed, with a lease on the remote's state it
# showed, over a rewritten branch only on P; commit text is shown with control
# characters replaced by ?, as escape codes in a message could hide lines of
# the summary; and it never goes into submodules or runs hooks ("Credentials"
# in devjail/README.md).

# The guard's settings (host-shell.bash's DEVJAIL_GIT_SETTINGS), read from its
# file rather than kept twice, as key=value lines. Without eval: the array's
# lines between its parentheses, one setting each.
read_guard_settings() {
    sed --quiet '/^DEVJAIL_GIT_SETTINGS=(/,/^)/{/^DEVJAIL_GIT_SETTINGS=(/d;/^)/d;s/^ *//;p;}' "${host_shell_file}"
}

# Sets push_git_options: -c for each of the guard's settings and for what
# only pushing needs.
set_push_git_options() {
    local guard_settings=() guard_setting
    mapfile -t guard_settings < <(read_guard_settings)
    ((${#guard_settings[@]} > 0)) || die "no git settings in ${host_shell_file}: the package is broken"
    push_git_options=()
    for guard_setting in "${guard_settings[@]}"; do
        [[ ${guard_setting} =~ ^[A-Za-z][A-Za-z.]*=.+$ ]] || die "odd setting in ${host_shell_file}: ${guard_setting}"
        push_git_options+=(-c "${guard_setting}")
    done
    # log.mailmap: .mailmap is the box's file, and could show the user's name
    # on its commits. core.commitGraph and the bitmaps: files in .git the box can
    # write, which git trusts for parents and reachability. gc and
    # maintenance: nothing long-running or pruning in a popup.
    push_git_options+=(
        -c log.mailmap=false
        -c core.commitGraph=false
        -c pack.useBitmaps=false
        -c push.useBitmaps=false
        -c gc.auto=0
        -c maintenance.auto=false
    )
}

# git on the checkout's own .git, whatever the environment says.
# GIT_NO_REPLACE_OBJECTS: refs/replace is the box's to write, and would show
# one commit in place of another.
push_git() {
    GIT_NO_REPLACE_OBJECTS=1 git --git-dir="${push_git_directory}" --work-tree="${push_checkout_root}" "${push_git_options[@]}" "$@"
}

# Makes control characters but tab and newline visible as '?', so text from a
# commit can't move the cursor, erase lines or recolour what's around it.
sanitize_text() {
    tr '\000-\010\013-\037\177' '?'
}

# The commits about to be pushed, newest first, for the summary and the views.
# Without colour, as sanitize_text would mangle git's own escape codes.
show_new_commits() {
    push_git log --no-color --no-mailmap --no-textconv --no-ext-diff "$@" \
        "${local_commit}" --not "${known_remote_heads[@]}" | sanitize_text
}

# The commits a force push takes off the remote's branch, newest first: those
# on the remote's branch that the local one lacks.
show_lost_commits() {
    push_git log --no-color --no-mailmap --no-textconv --no-ext-diff "$@" \
        "${remote_branch_commit}" --not "${local_commit}" | sanitize_text
}

# The remote's branch against the local one, commit by commit, so an amend or
# a rebase shows what changed in each commit rather than the whole diff. The
# two ranges spelled out, as remote...local needs a merge base, which a
# rewritten root commit has none of. Notes off: refs/notes is the box's.
show_range_diff() {
    push_git range-diff --no-color --no-notes \
        "${local_commit}..${remote_branch_commit}" "${remote_branch_commit}..${local_commit}" | sanitize_text
}

# Shows a view in less, from the launcher's PATH. The text has no escape
# codes left, so a -R in the user's LESS changes nothing.
page_text() {
    less --chop-long-lines
}

push_checkout() {
    local given_folder="" remote_name=""
    while (($# > 0)); do
        case "$1" in
        --remote)
            (($# >= 2)) || die "--remote needs a name"
            remote_name="$2"
            shift 2
            ;;
        --*) die "devjail push: unknown option $1" ;;
        *)
            [[ -z ${given_folder} ]] || die "devjail push takes one checkout"
            given_folder="$1"
            shift
            ;;
        esac
    done

    push_checkout_root="$(resolve_checkout "${given_folder}")"
    push_git_directory="${push_checkout_root}/.git"
    # What would point git elsewhere than the checkout's own .git and its
    # objects. GIT_DIR and GIT_WORK_TREE lose to the options anyway.
    unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES \
        GIT_COMMON_DIR GIT_NAMESPACE GIT_SHALLOW_FILE GIT_REPLACE_REF_BASE
    set_push_git_options

    # A symlink in .git would have the host's git write refs, reflogs or packs
    # through it, outside the checkout. git never makes one itself.
    local planted_link
    planted_link="$(find "${push_git_directory}" -type l -print -quit)"
    [[ -z ${planted_link} ]] ||
        die "${planted_link} is a symlink; git on the host would write through it. Look at it, remove it, then push again"
    # Alternates would let a push send objects of another repository on the
    # host. An alternates file without entries passes: git skips empty lines
    # and lines starting with #, and Claude Code's sandbox leaves an empty one
    # behind as a mount point (with .claude-sandbox-noreplace folders beside
    # it; seen 2026-12-21). Any other line is refused, and shown (the first
    # ten, without control characters), so the user can judge it without
    # opening the file.
    local alternates_file="${push_git_directory}/objects/info/alternates"
    if [[ -e ${alternates_file} ]]; then
        [[ -f ${alternates_file} ]] ||
            die "${alternates_file} isn't a file. Look at it, remove it, then push again"
        local alternates_entries
        alternates_entries="$(grep --text --invert-match --extended-regexp '^(#|$)' "${alternates_file}" || true)"
        if [[ -n ${alternates_entries} ]]; then
            say "${alternates_file} points git at objects outside the checkout:"
            head --lines 10 <<<"${alternates_entries}" | sanitize_text | indent_lines
            die "devjail push won't push with alternates. Remove the file (rm ${alternates_file}), then push again"
        fi
    fi
    # A shallow file hides history from what's shown.
    [[ ! -e ${push_git_directory}/shallow ]] ||
        die "${push_git_directory}/shallow exists: devjail push doesn't handle shallow checkouts"

    # The branch the box has checked out, and its commit, taken once: what's
    # shown is what's pushed, even if the box commits on meanwhile.
    local branch_ref branch_name
    branch_ref="$(push_git symbolic-ref --quiet HEAD)" ||
        die "HEAD is detached: check out a branch in the box, then push again"
    branch_name="${branch_ref#refs/heads/}"
    if [[ ${branch_ref} != refs/heads/* ]] || ! push_git check-ref-format --branch "${branch_name}" >/dev/null 2>&1; then
        die "HEAD points at ${branch_ref}, not a branch"
    fi
    local_commit="$(push_git rev-parse --verify --quiet "${branch_ref}^{commit}")" ||
        die "${branch_name} has no commits yet"

    # The remote, from .git/config only, which the box can't write while it
    # runs: a remote git would otherwise take from the legacy .git/remotes or
    # .git/branches files is the box's.
    local configured_remotes=() remote_url_key
    while read -r remote_url_key _; do
        remote_url_key="${remote_url_key#remote.}"
        remote_url_key="${remote_url_key%.url}"
        [[ " ${configured_remotes[*]} " == *" ${remote_url_key} "* ]] || configured_remotes+=("${remote_url_key}")
    done < <(push_git config --local --get-regexp '^remote\..*\.url$' || true)
    if [[ -z ${remote_name} ]]; then
        if [[ " ${configured_remotes[*]} " == *" origin "* ]]; then
            remote_name=origin
        elif ((${#configured_remotes[@]} == 1)); then
            remote_name="${configured_remotes[0]}"
        elif ((${#configured_remotes[@]} == 0)); then
            die "${push_git_directory}/config has no remote; add one on the host (devjail unlock, git remote add, devjail lock)"
        else
            die "several remotes and no origin (${configured_remotes[*]}): name one with --remote"
        fi
    fi
    [[ " ${configured_remotes[*]} " == *" ${remote_name} "* ]] ||
        die "no remote ${remote_name} in ${push_git_directory}/config"
    local push_url
    push_url="$(push_git remote get-url --push "${remote_name}")"

    # Fetched first, so the box sees the remote's branches to rebase onto,
    # and the host has the objects to compare with. Then the remote's own
    # word on its branches, as the box can rewrite refs/remotes at any time.
    say "fetching ${remote_name} (${push_url})"
    push_git fetch --no-recurse-submodules --no-write-fetch-head --quiet "${remote_name}" ||
        die "fetching ${remote_name} failed"
    local remote_heads
    remote_heads="$(push_git ls-remote "${remote_name}" 'refs/heads/*')" ||
        die "listing the branches of ${remote_name} failed"
    local remote_branch_commit="" remote_head_commit remote_head_ref
    known_remote_heads=()
    while read -r remote_head_commit remote_head_ref; do
        [[ -n ${remote_head_commit} ]] || continue
        if [[ ${remote_head_ref} == "${branch_ref}" ]]; then
            remote_branch_commit="${remote_head_commit}"
        fi
        if push_git cat-file -e "${remote_head_commit}^{commit}" 2>/dev/null; then
            known_remote_heads+=("${remote_head_commit}")
        elif [[ ${remote_head_ref} == "${branch_ref}" ]]; then
            die "${remote_name}'s ${branch_name} moved while fetching; push again"
        fi
    done <<<"${remote_heads}"

    if [[ ${remote_branch_commit} == "${local_commit}" ]]; then
        say "fetched; ${branch_name} is the same on ${remote_name}, nothing to push"
        return 0
    fi
    # The remote's branch at a commit the local one lacks: an amend or a rebase
    # in the box rewrote it, or someone else pushed to it. Pushing then
    # overwrites the remote's branch, so it takes P rather than p, and the
    # summary lists what the remote's branch loses.
    local needs_force=false rewrites_default_branch=false
    if [[ -n ${remote_branch_commit} ]] && ! push_git merge-base --is-ancestor "${remote_branch_commit}" "${local_commit}"; then
        needs_force=true
        # A rewrite of the remote's default branch gets a warning, not a
        # refusal (refused until 2026-12-22, which blocked amending in a
        # project where main is the only branch). P, the list of what it
        # loses and the lease stay as for any branch; a forge's branch
        # protection guards shared ones. The remote's own HEAD names it, not
        # refs/remotes/<remote>/HEAD, which is the box's. Without an answer,
        # or a remote without a HEAD, no warning: it's only that, and the
        # push itself would show a remote that's down.
        local remote_head_listing default_branch_ref
        remote_head_listing="$(push_git ls-remote --symref "${remote_name}" HEAD 2>/dev/null)" || remote_head_listing=""
        default_branch_ref="$(sed --quiet 's/^ref: \(refs\/heads\/[^[:space:]]*\)[[:space:]]\{1,\}HEAD$/\1/p' <<<"${remote_head_listing}")"
        [[ ${default_branch_ref} != "${branch_ref}" ]] || rewrites_default_branch=true
    fi

    # devjail push doesn't handle Git LFS yet: its pre-push hook is off here,
    # and .lfsconfig, which says where the objects go, is the box's file.
    if push_git grep --quiet --fixed-strings 'filter=lfs' "${local_commit}" -- ':(glob)**/.gitattributes' 2>/dev/null; then
        die "${branch_name} uses Git LFS, which devjail push doesn't handle yet"
    fi

    local commit_count
    commit_count="$(push_git rev-list --count "${local_commit}" --not "${known_remote_heads[@]}")"
    local remote_state="new branch"
    [[ -z ${remote_branch_commit} ]] || remote_state="at ${remote_branch_commit:0:12}"
    # Said up front, so a rewrite never reads like an ordinary push.
    [[ ${needs_force} == false ]] || remote_state+=", rewritten: needs a force push"
    printf '\n  checkout  %s\n  remote    %s  %s\n  branch    %s -> %s/%s (%s)\n  pushes    %s commit(s), ending in %s\n\n' \
        "${push_checkout_root}" "${remote_name}" "${push_url}" "${branch_name}" "${remote_name}" "${branch_name}" \
        "${remote_state}" "${commit_count}" "${local_commit:0:12}"
    # The newest twenty, each with its author: the box commits as whoever it
    # likes.
    show_new_commits --max-count 20 --format='  %h %s%n           %an <%ae>, %ar'
    if ((commit_count > 20)); then
        printf '  … and %d more: [s] lists them all\n' $((commit_count - 20))
    fi

    # Submodules aren't pushed from here (their config is the box's to
    # write), so a commit that moves one needs that commit on the
    # submodule's remote first.
    local moved_submodules
    moved_submodules="$(push_git log --no-color --format= --raw --no-renames -r "${local_commit}" --not "${known_remote_heads[@]}" |
        grep '^:\(160000 [0-7]*\|[0-7]* 160000\) ' | cut --fields 2 | sort --unique | sanitize_text || true)"
    if [[ -n ${moved_submodules} ]]; then
        say "these commits move submodules; their commits must be on the submodules' remotes first, as devjail push doesn't push submodules:"
        indent_lines <<<"${moved_submodules}"
    fi

    # What a force push takes off the remote's branch: its commits that the
    # local one lacks, newest twenty with their authors. After an amend or a rebase
    # their new versions are among the commits above; [r] pairs them up.
    if [[ ${needs_force} == true ]]; then
        local lost_count
        lost_count="$(push_git rev-list --count "${remote_branch_commit}" --not "${local_commit}")"
        printf '\n  %s/%s loses %s commit(s), which %s lacks:\n\n' \
            "${remote_name}" "${branch_name}" "${lost_count}" "${branch_name}"
        show_lost_commits --max-count 20 --format='  %h %s%n           %an <%ae>, %ar'
        if ((lost_count > 20)); then
            printf '  … and %d more: [r] shows them all\n' $((lost_count - 20))
        fi
        # Right under the list, where it's read before the question.
        if [[ ${rewrites_default_branch} == true ]]; then
            printf '\n'
            say "${branch_name} is ${remote_name}'s default branch: whoever pulled it has these commits, and their next pull won't fast-forward"
        fi
    fi

    # p pushes what adds to the remote's branch, P also what overwrites it,
    # so a rewrite is never pushed by the key an ordinary push takes. On a
    # rewrite, p says so and asks again. P on a fast-forward pushes it as p
    # would: the lease and the push are the same, nothing gets overwritten.
    local push_question="Push ${commit_count} commit(s) to ${remote_name}/${branch_name}? [p]ush, [d]iff, [s]tat, [n]o: "
    [[ ${needs_force} == false ]] ||
        push_question="Force-push ${commit_count} commit(s) to ${remote_name}/${branch_name}? [P] force push, [d]iff, [s]tat, [r]ange-diff, [n]o: "
    local answer=""
    while true; do
        printf '\n'
        # Without an answer to read (no terminal, end of input), nothing is
        # pushed. The question printed, as read -p shows its prompt only for
        # input from a terminal.
        printf '%s' "${push_question}"
        read -r answer || answer=n
        case "${answer}" in
        p)
            [[ ${needs_force} == true ]] || break
            say "${remote_name}/${branch_name} has commits ${branch_name} lacks (listed above), so p doesn't push it: that needs a force push, which is P"
            ;;
        P) break ;;
        d | D) show_new_commits --patch --stat --format='commit %H%nAuthor: %an <%ae>%nDate:   %ad%n%n%w(0,4,4)%B' | page_text ;;
        s | S) show_new_commits --stat --format='commit %H%nAuthor: %an <%ae>%nDate:   %ad%n%n%w(0,4,4)%B' | page_text ;;
        # On a rewrite only: without one there's no old version to pair the
        # commits with (a new branch has no remote commit at all).
        r | R)
            if [[ ${needs_force} == true ]]; then
                show_range_diff | page_text
            else
                say "nothing was rewritten, so there's no range-diff: d shows the commits"
            fi
            ;;
        *)
            say "nothing pushed"
            return 0
            ;;
        esac
    done

    # The commit shown, by its hash, to the branch's full name, with a lease
    # on the remote's state shown (empty: the branch must not exist yet), so
    # a remote that moved meanwhile refuses instead of getting something the
    # summary didn't show. A lease with the expected commit lets git overwrite the
    # branch, so a fast-forward, a new branch and a rewrite on P are the same
    # push: which one it is was checked above.
    push_git push --no-verify --no-recurse-submodules \
        "--force-with-lease=${branch_ref}:${remote_branch_commit}" \
        "${remote_name}" "${local_commit}:${branch_ref}" ||
        die "pushing to ${remote_name} failed"
    if [[ ${needs_force} == true ]]; then
        say "force-pushed ${commit_count} commit(s) to ${remote_name}/${branch_name}, over ${remote_branch_commit:0:12}"
    else
        say "pushed ${commit_count} commit(s) to ${remote_name}/${branch_name}"
    fi
}

# For the host's tmux binding: opens a popup running devjail push for the
# checkout of the box in the given pane, on the given client. The pane's mark
# comes from the launcher (mark_pane), which runs on the host; the box can't
# reach tmux to set one.
popup_for_pane() {
    (($# == 2)) || die "devjail popup takes a client and a pane: devjail popup '#{client_name}' '#{pane_id}'"
    local client_name="$1"
    local pane_id="$2"
    command -v tmux >/dev/null || die "tmux is missing"
    local pane_checkout
    pane_checkout="$(tmux show-options -p -q -v -t "${pane_id}" @devjail_checkout)" || pane_checkout=""
    if [[ -z ${pane_checkout} ]]; then
        tmux display-message -c "${client_name}" "devjail: no box runs in this pane"
        return 0
    fi
    # -E closes it when push ends, which waits for Enter first so its last
    # words stay readable. The title is a format: # doubled.
    local popup_title=" devjail push: ${pane_checkout##*/} "
    tmux display-popup -c "${client_name}" -t "${pane_id}" -E -w 90% -h 85% \
        -T "${popup_title//#/##}" \
        "${BASH}" "${launcher_path}" push --wait "${pane_checkout}"
}

# The command devjail -- runs in the box; empty for a login shell.
requested_command=()
case "${1:-}" in
"") ;;
--)
    # The rest is the command and its arguments, taken as they are: devjail
    # reads no options after --. Then on as for a shell, through all of a
    # start's or a join's checks.
    shift
    # Wrong usage, so 2, as for an unknown subcommand.
    if (($# == 0)); then
        say "devjail -- needs a command to run in the box"
        exit 2
    fi
    requested_command=("$@")
    ;;
--help | -h)
    usage
    exit 0
    ;;
lock | unlock)
    (($# <= 2)) || {
        usage >&2
        exit 2
    }
    "${1}_checkout" "${2:-}"
    exit
    ;;
remove)
    # Apart from lock and unlock, as it also takes --yes.
    shift
    remove_checkout "$@"
    exit
    ;;
init)
    # bash only: the guard hooks PROMPT_COMMAND. Before anything that needs
    # podman or nix, as every new host shell runs it.
    [[ $# == 2 && $2 == bash ]] || die "devjail init takes one shell: bash"
    cat "${host_shell_file}"
    exit
    ;;
push)
    shift
    if [[ ${1:-} == --wait ]]; then
        # From the popup: Enter before it closes, so its last words stay
        # readable, also after a refusal. In a subshell with errexit set
        # again inside, as a function on the left of || would run without it.
        shift
        set +o errexit
        (
            set -o errexit
            push_checkout "$@"
        )
        push_status=$?
        set -o errexit
        # Printed, not read -p's prompt, which bash shows only for input from
        # a terminal.
        printf 'Enter closes this popup ' >&2
        read -r || true
        exit "${push_status}"
    fi
    push_checkout "$@"
    exit
    ;;
popup)
    shift
    popup_for_pane "$@"
    exit
    ;;
*)
    usage >&2
    exit 2
    ;;
esac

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
    # Refused under 2 GiB, too little for a box to run rust-analyzer: a reserve
    # that big is taken for a mistake in the settings.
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
if ! is_immutable "${git_config}"; then
    die "$(printf '%s\n' \
        "${git_config} isn't immutable, so the box could set what the host's git runs." \
        "Set the flag once (host commands that write the config then fail until devjail unlock):" \
        "  devjail lock ${project_root}")"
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
# any time. Warned about, not refused: the user may have made either.
# - A repository further down, whose config the host's git runs when it works
#   there: a .git (folder or file) other than the checkout's own, or a bare
#   layout (HEAD beside objects/ and refs/), which git finds without a .git.
#   host-shell.bash keeps a host shell's git from finding either.
# - Index entries marked skip-worktree or assume-unchanged: git status and
#   git diff leave their changes out, so a review misses them, and a switch
#   of nixfiles builds them all the same. The marks live in the index,
#   which the box writes when it stages. git ls-files on the host runs
#   nothing, as the checkout's config is immutable.
warn_about_checkout() {
    local found_path planted_repositories=() hidden_entries
    # find prints each .git, and the folder of each file named HEAD, which
    # the loop checks for objects/ and refs/ beside it: find's own -execdir
    # refuses a PATH with a relative entry, and its error would go unseen. The
    # warning lists the first five.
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
mkdir --parents "${checkouts_file%/*}"
if ! grep --quiet --fixed-strings --line-regexp -- "${project_root}" "${checkouts_file}" 2>/dev/null; then
    printf '%s\n' "${project_root}" >>"${checkouts_file}"
fi

# --- The box ------------------------------------------------------------------

name_box "${project_root}"

# The shell to open, also when joining: in the current directory when that's in
# the project (mounted at the same path), else at the project's root. Named
# in argv[0] with own_shell_name (in "On exit").
current_directory="$(realpath "${PWD}")"
if [[ ${current_directory} == "${project_root}" || ${current_directory} == "${project_root}/"* ]]; then
    shell_directory="${current_directory}"
else
    shell_directory="${project_root}"
fi

# Opens the login shell, or runs the command given after --, and when it was
# the last devjail shell in the box, stops the box (which --rm then removes).
# Returns the shell's status, or the command's.
open_shell() {
    local shell_status=0
    # stdin always, so a script can pipe into a command. A terminal for the
    # shell always, for a command only when stdin and stdout are both one: a
    # terminal in the box would echo a pipe's input, take its control bytes
    # for keys (Ctrl+C, Ctrl+D) and turn the output's \n into \r\n, and podman
    # warns when stdin isn't one. The pane mark only with a terminal, as only then
    # is the command what the pane shows, not a script's step that happens to
    # run there.
    local exec_options=(--interactive --workdir "${shell_directory}")
    if ((${#requested_command[@]} == 0)) || [[ -t 0 && -t 1 ]]; then
        exec_options+=(--tty --env "TERM=${TERM:-xterm-256color}")
        mark_pane
    fi
    # argv[0] of the box's bash carries this launcher's name for it, with the
    # marker that stop_if_last_out counts. A command runs in a login shell,
    # for the profile's PATH, and isn't the last of its -c string: bash would
    # exec that one in its own place, dropping the name, and the box would
    # count as empty while the command runs. The exit after it keeps the
    # named bash waiting, and passes the command's status on.
    local box_shell=(bash -c 'exec -a "$1" bash --login' bash "${own_shell_name}")
    if ((${#requested_command[@]} > 0)); then
        local command_script='"$@"; exit "$?"'
        box_shell=(bash -c 'exec -a "$1" bash --login -c "$2" "$1" "${@:3}"'
            bash "${own_shell_name}" "${command_script}" "${requested_command[@]}")
    fi
    start_exit_watch
    # The pipe closed for podman, so a client that lingers after the
    # launcher can't keep the watcher waiting.
    podman exec "${exec_options[@]}" "${box_name}" "${box_shell[@]}" {exit_watch_fd}>&- || shell_status=$?
    unmark_pane
    stop_if_last_out
    # Only now: a launcher killed during its own stop has the watcher do it
    # again, which does no harm.
    finish_exit_watch
    return "${shell_status}"
}

if box_is_running; then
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
    # rather than stripped by a parser in the launcher.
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
# Before podman run, so a Ctrl+C during it stops what it started.
unfinished_box="${box_name}"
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

# From here on a failure stops the box, so that no later devjail joins one that
# is only half set up.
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
scratch_activate_log="${activate_log}"
if ! in_box 'PATH="$1/bin:${PATH}" "$2/activate"' "${nix_package}" "${activation_package}" >"${activate_log}" 2>&1; then
    stop_box
    # Kept, as the message below names it.
    scratch_activate_log=""
    say "activate failed in the box; stopped it. The end of its output:"
    tail --lines 20 "${activate_log}" | sed 's/^/  /' >&2
    say "full log: ${activate_log}"
    exit 1
fi
rm --force "${activate_log}"
scratch_activate_log=""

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
# Reported, not refused, until devjail's own seccomp profile denies them (step 5).
if in_box 'unshare --user true' >/dev/null 2>&1; then
    say "note: user namespaces work in the box (podman's seccomp profile; devjail's own comes in step 5)"
fi

# Set up and checked: from here on the last shell out stops it, as for a
# joined box.
unfinished_box=""
open_shell
