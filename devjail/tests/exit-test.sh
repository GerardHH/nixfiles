#!/usr/bin/env bash
#
# Tests the launcher's EXIT trap and its exit watch (its "On exit" section,
# taken from launcher.sh as it is) without podman or tmux: stand-ins log what
# would have run. Each case is a script that sets the state the launcher
# would be in, then ends normally, with die, or by a signal sent to its
# process group, as Ctrl+C and a closed tmux pane send them.
#
# - A marked pane is unmarked on every way out: a normal exit, die, Ctrl+C
#   (SIGINT), SIGTERM and SIGHUP.
# - A box that has had no shell yet is stopped; activate's scratch log is
#   removed.
# - A closed pane during a shell (SIGHUP to the process group) has the exit
#   watch leave the box: stopped when no other devjail shell is in it; else
#   the shell the launcher left behind gets a SIGHUP, to its process group
#   when it leads one, then a SIGKILL if it stays; counted again after, so a
#   shell that left meanwhile still gets the box stopped; never stopped when
#   podman can't list the box.
# - The watch does it also after a second SIGHUP right behind the first, as
#   the host's bash in a closed pane sends, and after a SIGKILL of the
#   launcher alone; and does nothing once the launcher said it left itself.
# - Nothing set, nothing runs (devjail init bash at every shell start), and
#   the exit status stays that of the exit or the signal.
#
# Usage:
#   exit-test.sh [devjail folder]
#
#   The folder holds launcher.sh; by default the one above this script.
#   Needs bash, coreutils, grep and sed. Runs as devjail's flake check
#   devjail-exit too (tests/checks.nix).
#
# Environment:
#   TMPDIR - where its scratch files go, removed at the exit.
#
# Outputs:
#   One line per check (PASS or FAIL) and a summary.
#
# Returns:
#   0 when every check passed, 1 when any failed, 2 on wrong usage.

# The stand-ins' and the cases' commands are in single quotes on purpose: they
# expand in the case's script, not here.
# shellcheck disable=SC2016
set -o errexit -o nounset -o pipefail

if (($# > 1)); then
    sed --quiet '/^# Usage:/,/^# Environment:/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//' >&2
    exit 2
fi
devjail_folder="$(realpath "${1:-$(dirname "${BASH_SOURCE[0]}")/..}")"
launcher_file="${devjail_folder}/launcher.sh"

pass_count=0
fail_count=0

# Prints one result line and counts it.
record() {
    local result_kind="$1"
    local message="$2"
    printf '%-4s %s\n' "${result_kind}" "${message}"
    case "${result_kind}" in
    PASS) pass_count=$((pass_count + 1)) ;;
    FAIL) fail_count=$((fail_count + 1)) ;;
    *) ;;
    esac
}

# PASS when the condition's command succeeds, else FAIL.
expect() {
    local message="$1"
    shift
    if "$@"; then record PASS "${message}"; else record FAIL "${message}"; fi
}

scratch_directory="$(mktemp --directory --tmpdir devjail-exit-test.XXXXXX)"
trap 'rm --recursive --force "${scratch_directory}"' EXIT

# The section from its header to the next one, as the launcher has it.
exit_section_file="${scratch_directory}/on-exit.bash"
sed --quiet '/^# --- On exit/,/^# --- /p' "${launcher_file}" | sed '$d' >"${exit_section_file}"
expect "launcher.sh has an On exit section with its trap" \
    grep --quiet --line-regexp 'trap on_exit EXIT' "${exit_section_file}"
# The launcher's own say, as the trap's writes to a closed stderr go
# through it.
say_function_file="${scratch_directory}/say.bash"
sed --quiet '/^say() {$/,/^}$/p' "${launcher_file}" >"${say_function_file}"
expect "launcher.sh has a say function" grep --quiet '^say() {$' "${say_function_file}"

calls_log="${scratch_directory}/calls.log"
scratch_log="${scratch_directory}/activate.log"
# The fake box's processes for podman top, one "pid pgid args" a line. A
# word ignores-hup in a line keeps that process through a SIGHUP;
# leaves-with-own takes it away with any signal to the launcher's own shell,
# as a shell that leaves in another pane meanwhile. No file: podman can't
# list the box.
box_processes="${scratch_directory}/box-processes"
# Where the exit watch writes, as it would to the state folder.
exit_watch_log="${scratch_directory}/exit-watch.log"

# Writes a case's script: the launcher's options, stand-ins for what the
# section calls, the section itself, the case's state, then how it ends.
write_case() {
    local case_file="$1"
    local case_state="$2"
    local case_ending="$3"
    {
        printf 'set -o errexit -o nounset -o pipefail\n'
        printf 'calls_log=%q box_processes=%q\n' "${calls_log}" "${box_processes}"
        cat "${say_function_file}"
        printf '%s\n' \
            'tmux() { printf "tmux %s\n" "$*" >>"${calls_log}"; }' \
            'die() { say "$1"; exit 1; }' \
            'fake_box_running=true' \
            'box_is_running() { [[ ${fake_box_running} == true ]]; }' \
            'warn_about_checkout() { printf "warning\n" >&2; printf "warn_about_checkout\n" >>"${calls_log}"; }'
        # podman: top lists the fake box's processes; exec is only ever
        # signal_own_shell's kill, logged as "podman signal <signal>
        # <target>" and done on the list (a negative target is a process
        # group); the rest is logged as called.
        cat <<'END_OF_FAKE_PODMAN'
podman() {
    case "$1" in
    top)
        [[ -f ${box_processes} ]] || return 125
        printf 'PID PGID COMMAND\n'
        cat "${box_processes}"
        ;;
    exec)
        local signal_name="${*: -2:1}" signal_target="${*: -1}"
        printf 'podman signal %s %s\n' "${signal_name}" "${signal_target}" >>"${calls_log}"
        local process_id process_group process_args kept_processes=""
        while read -r process_id process_group process_args; do
            local is_target=false
            if [[ ${signal_target} == -* ]]; then
                [[ ${process_group} != "${signal_target#-}" ]] || is_target=true
            else
                [[ ${process_id} != "${signal_target}" ]] || is_target=true
            fi
            if [[ ${is_target} == true && ${signal_name} == HUP && ${process_args} == *ignores-hup* ]]; then
                is_target=false
            fi
            [[ ${process_args} != *leaves-with-own* ]] || is_target=true
            [[ ${is_target} == true ]] || kept_processes+="${process_id} ${process_group} ${process_args}"$'\n'
        done <"${box_processes}"
        printf '%s' "${kept_processes}" >"${box_processes}"
        ;;
    *) printf 'podman %s\n' "$*" >>"${calls_log}" ;;
    esac
}
END_OF_FAKE_PODMAN
        cat "${exit_section_file}"
        printf '%s\n' "${case_state}" "${case_ending}"
    } >"${case_file}"
}

# Writes the fake box's processes, one argument a line; none for a box
# podman can't list.
set_box_processes() {
    rm --force "${box_processes}"
    (($# == 0)) || printf '%s\n' "$@" >"${box_processes}"
}

# Runs a case's script; with a signal, sends it once the script waits on its
# child: to the script's process group, twice 10 ms apart with "twice" (a
# closed pane under the host's bash), or to the script alone with "alone".
# Sets case_status, which the conditions given to eval read, where shellcheck
# doesn't look.
# shellcheck disable=SC2034
run_case() {
    local case_file="$1"
    local signal_name="${2:-}"
    local signal_mode="${3:-group}"
    : >"${calls_log}"
    : >"${exit_watch_log}"
    case_status=0
    # The case's stderr off, where die and say write; a case that needs it
    # closed closes it itself.
    if [[ -z ${signal_name} ]]; then
        bash "${case_file}" 2>/dev/null || case_status=$?
        return 0
    fi
    # Job control: the script gets a process group of its own, whose id is
    # its pid, as a pane's process has.
    set -o monitor
    bash "${case_file}" 2>/dev/null &
    local case_pid=$!
    set +o monitor
    sleep 0.5
    case "${signal_mode}" in
    alone) kill -s "${signal_name}" -- "${case_pid}" ;;
    twice)
        kill -s "${signal_name}" -- "-${case_pid}"
        sleep 0.01
        kill -s "${signal_name}" -- "-${case_pid}" 2>/dev/null || true
        ;;
    *) kill -s "${signal_name}" -- "-${case_pid}" ;;
    esac
    # Its stderr off: bash reports a job ended by a signal there ("Hangup").
    wait "${case_pid}" 2>/dev/null || case_status=$?
}

calls_have() {
    grep --quiet --fixed-strings --line-regexp -- "$1" "${calls_log}"
}

# Waits up to 10 s for the exit watch to finish leaving the box, which it
# does after the case's script has ended.
wait_for_watch() {
    local wait_round
    for ((wait_round = 0; wait_round < 100; wait_round++)); do
        ! grep --quiet 'watch done$' "${exit_watch_log}" || return 0
        sleep 0.1
    done
    return 1
}

marked_pane='project_root=/checkout TMUX=socket TMUX_PANE=%7; mark_pane'
unmark_call='tmux set-option -p -u -t %7 @devjail_checkout'

case_file="${scratch_directory}/case.bash"

write_case "${case_file}" "${marked_pane}" 'exit 0'
run_case "${case_file}"
expect "a normal exit unmarks the pane" eval 'test "${case_status}" = 0 && calls_have "${unmark_call}"'

write_case "${case_file}" "${marked_pane}" 'die "refused"'
run_case "${case_file}"
expect "die unmarks the pane, and exits 1" eval 'test "${case_status}" = 1 && calls_have "${unmark_call}"'

for signal_name in INT TERM HUP; do
    write_case "${case_file}" "${marked_pane}" 'sleep 30'
    run_case "${case_file}" "${signal_name}"
    expect "SIG${signal_name} unmarks the pane" calls_have "${unmark_call}"
done

write_case "${case_file}" "${marked_pane}; unfinished_box=devjail-box-1234" 'sleep 30'
run_case "${case_file}" INT
expect "Ctrl+C before the first shell stops the unfinished box, with status 130" \
    eval 'test "${case_status}" = 130 && calls_have "podman stop --time 0 devjail-box-1234"'

# A closed pane while the launcher's shell runs: the state open_shell is
# in, its shell (pid 12, leading group 12) left behind in the box. The
# watch starts in the case's ending, after the rest of its state, which the
# watcher takes as it is when it forks.
open_shell_state="${marked_pane}; box_name=devjail-box-1234; own_shell_name=devjail-shell:own"
open_shell_state+="; exit_watch_log=$(printf '%q' "${exit_watch_log}")"
# open_shell's start of the watch, and its podman exec with the pipe closed
# for it, as the launcher does.
shell_stand_in='start_exit_watch; sleep 30 {exit_watch_fd}>&-'
own_shell='12 12 devjail-shell:own --login'
other_shell='30 30 devjail-shell:other --login'
# Read in the conditions given to eval, where shellcheck doesn't look.
# shellcheck disable=SC2034
box_stop_call='podman stop --time 2 devjail-box-1234'

set_box_processes '1 1 sleep infinity' "${own_shell}"
write_case "${case_file}" "${open_shell_state}" "${shell_stand_in}"
run_case "${case_file}" HUP
expect "a closed pane with no other shell in the box stops it and scans, with status 129" \
    eval 'wait_for_watch && test "${case_status}" = 129 && calls_have "${box_stop_call}" && calls_have warn_about_checkout'

set_box_processes '1 1 sleep infinity' "${own_shell}"
write_case "${case_file}" "${open_shell_state}" "${shell_stand_in}"
run_case "${case_file}" HUP twice
expect "a second SIGHUP right behind the first still has the box stopped" \
    eval 'wait_for_watch && calls_have "${box_stop_call}"'

set_box_processes '1 1 sleep infinity' "${own_shell}"
write_case "${case_file}" "${open_shell_state}" "${shell_stand_in}"
run_case "${case_file}" KILL alone
expect "a SIGKILL of the launcher alone still has the box stopped" \
    eval 'wait_for_watch && calls_have "${box_stop_call}"'

set_box_processes '1 1 sleep infinity' "${own_shell}"
write_case "${case_file}" "${open_shell_state}" 'start_exit_watch; finish_exit_watch; exit 0'
run_case "${case_file}"
sleep 0.5
expect "once the launcher said it left the box itself, the watch does nothing" \
    eval 'test ! -s "${exit_watch_log}" && ! grep --quiet podman "${calls_log}"'

set_box_processes '1 1 sleep infinity' "${own_shell}" "${other_shell}"
write_case "${case_file}" "${open_shell_state}" "${shell_stand_in}"
run_case "${case_file}" HUP
expect "a closed pane beside another shell hangs up its own shell's group and leaves the box up" \
    eval 'wait_for_watch && calls_have "podman signal HUP -12" && ! calls_have "${box_stop_call}" && ! grep --quiet own "${box_processes}"'

set_box_processes '1 1 sleep infinity' '12 7 devjail-shell:own --login' "${other_shell}"
write_case "${case_file}" "${open_shell_state}" "${shell_stand_in}"
run_case "${case_file}" HUP
expect "an own shell that leads no process group gets the SIGHUP alone" \
    eval 'wait_for_watch && calls_have "podman signal HUP 12" && ! calls_have "podman signal HUP -12"'

set_box_processes '1 1 sleep infinity' "${own_shell} ignores-hup" "${other_shell}"
write_case "${case_file}" "${open_shell_state}" "${shell_stand_in}"
run_case "${case_file}" HUP
expect "an own shell that outlives its SIGHUP gets a SIGKILL" \
    eval 'wait_for_watch && calls_have "podman signal HUP -12" && calls_have "podman signal KILL -12" && ! calls_have "${box_stop_call}"'

set_box_processes '1 1 sleep infinity' "${own_shell}" "${other_shell} leaves-with-own"
write_case "${case_file}" "${open_shell_state}" "${shell_stand_in}"
run_case "${case_file}" HUP
expect "a shell that leaves meanwhile in another pane is counted again, and the box stopped" \
    eval 'wait_for_watch && calls_have "podman signal HUP -12" && calls_have "${box_stop_call}"'

set_box_processes
write_case "${case_file}" "${open_shell_state}" "${shell_stand_in}"
run_case "${case_file}" HUP
expect "a running box podman can't list isn't stopped" \
    eval 'wait_for_watch && ! calls_have "${box_stop_call}" && ! calls_have warn_about_checkout'

set_box_processes
write_case "${case_file}" "${open_shell_state}; fake_box_running=false" "${shell_stand_in}"
run_case "${case_file}" HUP
expect "a box gone already is only scanned for" \
    eval 'wait_for_watch && ! calls_have "${box_stop_call}" && calls_have warn_about_checkout'

: >"${scratch_log}"
write_case "${case_file}" "scratch_activate_log=$(printf '%q' "${scratch_log}")" 'sleep 30'
run_case "${case_file}" TERM
expect "SIGTERM during activate removes its scratch log" test ! -e "${scratch_log}"

write_case "${case_file}" "" 'exit 3'
run_case "${case_file}"
expect "with nothing to undo, nothing runs, and the status stays" \
    eval 'test "${case_status}" = 3 && test ! -s "${calls_log}"'

write_case "${case_file}" "project_root=/checkout; unset TMUX TMUX_PANE; mark_pane" 'exit 0'
run_case "${case_file}"
expect "outside tmux, nothing is marked or unmarked" test ! -s "${calls_log}"

printf '\n%d passed, %d failed\n' "${pass_count}" "${fail_count}"
((fail_count == 0))
