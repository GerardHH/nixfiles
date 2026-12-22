#!/usr/bin/env bash
#
# Tests the launcher's EXIT trap (its "On exit" section, taken from
# launcher.sh as it is) without podman or tmux: stand-ins log what would
# have run. Each case is a script that sets the state the launcher would
# be in, then ends normally, with die, or by a signal sent to its process
# group, as Ctrl+C and a closed tmux pane send them.
#
# - A marked pane is unmarked on every way out: a normal exit, die, Ctrl+C
#   (SIGINT), SIGTERM and SIGHUP.
# - A box that has had no shell yet is stopped; a launcher whose shell was
#   open runs the last-one-out stop; activate's scratch log is removed.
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

calls_log="${scratch_directory}/calls.log"
scratch_log="${scratch_directory}/activate.log"

# Writes a case's script: the launcher's options, stand-ins for what the
# section calls, the section itself, the case's state, then how it ends.
write_case() {
    local case_file="$1"
    local case_state="$2"
    local case_ending="$3"
    {
        printf 'set -o errexit -o nounset -o pipefail\n'
        printf 'calls_log=%q\n' "${calls_log}"
        printf '%s\n' \
            'podman() { printf "podman %s\n" "$*" >>"${calls_log}"; }' \
            'tmux() { printf "tmux %s\n" "$*" >>"${calls_log}"; }' \
            'say() { :; }' \
            'die() { say "$1"; exit 1; }' \
            'stop_if_last_out() { printf "stop_if_last_out\n" >>"${calls_log}"; }'
        cat "${exit_section_file}"
        printf '%s\n' "${case_state}" "${case_ending}"
    } >"${case_file}"
}

# Runs a case's script; with a signal, sends it to the script's process group
# once the script waits on its child. Sets case_status, which the conditions
# given to eval read, where shellcheck doesn't look.
# shellcheck disable=SC2034
run_case() {
    local case_file="$1"
    local signal_name="${2:-}"
    : >"${calls_log}"
    case_status=0
    if [[ -z ${signal_name} ]]; then
        bash "${case_file}" || case_status=$?
        return 0
    fi
    # Job control: the script gets a process group of its own, whose id is
    # its pid, as a pane's process has.
    set -o monitor
    bash "${case_file}" &
    local case_pid=$!
    set +o monitor
    sleep 0.5
    kill -s "${signal_name}" -- "-${case_pid}"
    # Its stderr off: bash reports a job ended by a signal there ("Hangup").
    wait "${case_pid}" 2>/dev/null || case_status=$?
}

calls_have() {
    grep --quiet --fixed-strings --line-regexp -- "$1" "${calls_log}"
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

write_case "${case_file}" "${marked_pane}; shell_open=true" 'sleep 30'
run_case "${case_file}" HUP
expect "a closed pane during a shell runs the last-one-out stop, with status 129" \
    eval 'test "${case_status}" = 129 && calls_have stop_if_last_out'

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
