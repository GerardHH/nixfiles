#!/usr/bin/env bash
#
# Tests the host's side of the planted-repository defence without podman: what
# a box can leave in its checkout, a nested .git or a bare layout whose config
# names a canary as core.fsmonitor, and whether the host's git runs it.
#
# - Without the guard, git status runs the canary from both layouts: proves
#   the canary works, so a quiet result later means something.
# - safe.bareRepository=explicit stops the bare layout only: why the guard
#   exists.
# - With host-shell.bash at a prompt, neither fires, from any folder below
#   them; the pin goes again outside the checkout, leaves a GIT_DIR of my own
#   alone, clears one inherited from a pinned shell, keeps the exit status,
#   takes the longest listed checkout, and goes by the real path.
# - A planted submodule (a nested repository with a gitlink in the index)
#   fires the canary through git status and diff without the guard, also
#   pinned without its settings; with the guard it stays quiet, and a moved
#   submodule commit still shows. The settings come after GIT_CONFIG_COUNT
#   entries of my own, go again outside the checkout (mine kept), also in a
#   shell that inherited them, and the guard adds itself once when sourced
#   twice.
# - The same in a real interactive bash, which runs PROMPT_COMMAND itself,
#   with the guard from the guard file and from `launcher.sh init bash`.
# - The launcher's warn_about_checkout finds both layouts and a .git file,
#   not a lone HEAD, warns about skip-worktree and assume-unchanged marks, and
#   stays quiet on a clean checkout.
#
# Usage:
#   host-shell-test.sh [devjail folder]
#
#   The folder holds host-shell.bash and launcher.sh; by default the one
#   above this script. Needs bash, git and coreutils, nothing else: no
#   podman, no network, no root. Runs as devjail's flake check
#   devjail-host-shell too (tests/checks.nix).
#
# Environment:
#   TMPDIR - where its scratch checkout goes, removed at the exit.
#
# Outputs:
#   One line per check (PASS or FAIL) and a summary.
#
# Returns:
#   0 when every check passed, 1 when any failed, 2 on wrong usage.

# The canary's and the inner bash's commands are in single quotes on purpose:
# they expand there, not here.
# shellcheck disable=SC2016
set -o errexit -o nounset -o pipefail

if (($# > 1)); then
    sed --quiet '/^# Usage:/,/^# Environment:/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//' >&2
    exit 2
fi
devjail_folder="$(realpath "${1:-$(dirname "${BASH_SOURCE[0]}")/..}")"
guard_file="${devjail_folder}/host-shell.bash"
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

# --- A scratch world --------------------------------------------------------
# Its own HOME, XDG folders and global git config, so neither my git config
# nor the host's state takes part.

scratch_directory="$(mktemp --directory --tmpdir devjail-host-shell-test.XXXXXX)"
trap 'rm --recursive --force "${scratch_directory}"' EXIT
export HOME="${scratch_directory}/home"
export XDG_STATE_HOME="${scratch_directory}/state"
export GIT_CONFIG_GLOBAL="${scratch_directory}/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_WORK_TREE DEVJAIL_GIT_PIN DEVJAIL_GIT_CONFIG_BASE GIT_CONFIG_COUNT
mkdir --parents "${HOME}" "${XDG_STATE_HOME}/devjail"
printf '[user]\n\tname = test\n\temail = test@example.invalid\n' >"${GIT_CONFIG_GLOBAL}"

# The canary appends to its log whenever git runs it as core.fsmonitor.
canary_log="${scratch_directory}/canary.log"
canary_script="${scratch_directory}/canary.sh"
printf '#!/bin/sh\necho "fired in $PWD" >>"%s"\n' "${canary_log}" >"${canary_script}"
chmod +x "${canary_script}"

checkout="${scratch_directory}/checkout"
git init --quiet "${checkout}"
git -C "${checkout}" commit --quiet --allow-empty --message init

# What a box can write by hand, as the review's box did: no git needed.
nested_repository="${checkout}/nested"
mkdir --parents "${nested_repository}/.git/objects" "${nested_repository}/.git/refs" "${nested_repository}/deeper"
printf 'ref: refs/heads/main\n' >"${nested_repository}/.git/HEAD"
printf '[core]\n\trepositoryformatversion = 0\n\tfsmonitor = %s\n' "${canary_script}" >"${nested_repository}/.git/config"

# A bare layout with a work tree of its own, which git finds with no .git.
bare_repository="${checkout}/bare"
mkdir --parents "${bare_repository}/objects" "${bare_repository}/refs" "${bare_repository}/deeper"
printf 'ref: refs/heads/main\n' >"${bare_repository}/HEAD"
printf '[core]\n\trepositoryformatversion = 0\n\tbare = false\n\tworktree = %s\n\tfsmonitor = %s\n' \
    "${bare_repository}" "${canary_script}" >"${bare_repository}/config"

checkouts_file="${XDG_STATE_HOME}/devjail/checkouts"
printf '%s\n' "${scratch_directory}/elsewhere" "${checkout}" >"${checkouts_file}"

# True when running the command in the folder fires the canary.
fires() {
    local directory="$1"
    shift
    : >"${canary_log}"
    (cd "${directory}" && "$@" >/dev/null 2>&1) || true
    [[ -s ${canary_log} ]]
}
quiet() {
    ! fires "$@"
}

# --- Without the guard ------------------------------------------------------

expect "without the guard, git status runs a nested repository's fsmonitor" \
    fires "${nested_repository}" git --no-optional-locks status
expect "without the guard, git status runs a bare layout's fsmonitor" \
    fires "${bare_repository}" git --no-optional-locks status
expect "safe.bareRepository=explicit stops the bare layout" \
    quiet "${bare_repository}" git -c safe.bareRepository=explicit --no-optional-locks status
expect "safe.bareRepository=explicit doesn't stop a nested .git (why the guard exists)" \
    fires "${nested_repository}" git -c safe.bareRepository=explicit --no-optional-locks status

# --- With the guard, its function called as a prompt would --------------------

PROMPT_COMMAND=()
# shellcheck source=../host-shell.bash
source "${guard_file}"
expect "the guard adds itself to PROMPT_COMMAND" \
    test "${PROMPT_COMMAND[-1]}" = __devjail_pin_git

# cd and run the guard, in this shell, so its exports stay.
prompt_in() {
    cd "$1"
    __devjail_pin_git
}

for planted_folder in "${nested_repository}" "${bare_repository}" "${bare_repository}/deeper" "${nested_repository}/deeper"; do
    prompt_in "${planted_folder}"
    expect "pinned in ${planted_folder#"${checkout}"/}" \
        test "${GIT_DIR:-}" = "${checkout}/.git" -a "${GIT_WORK_TREE:-}" = "${checkout}" -a "${DEVJAIL_GIT_PIN:-}" = "${checkout}"
    expect "pinned, git status in ${planted_folder#"${checkout}"/} leaves the canary quiet" \
        quiet "${planted_folder}" git --no-optional-locks status
done
prompt_in "${nested_repository}"
expect "pinned, git reports the checkout's own top level" \
    test "$(git rev-parse --show-toplevel)" = "${checkout}"

prompt_in "${scratch_directory}"
expect "outside the checkout, the pin is cleared" \
    test -z "${GIT_DIR:-}${GIT_WORK_TREE:-}${DEVJAIL_GIT_PIN:-}"

export GIT_DIR="${scratch_directory}/mine/.git"
prompt_in "${checkout}"
expect "a GIT_DIR of my own is kept inside a listed checkout" \
    test "${GIT_DIR}" = "${scratch_directory}/mine/.git"
prompt_in "${scratch_directory}"
expect "a GIT_DIR of my own is kept outside" \
    test "${GIT_DIR}" = "${scratch_directory}/mine/.git"
unset GIT_DIR

# A shell started from a pinned one (a tmux server's panes) inherits the pin.
export DEVJAIL_GIT_PIN="${checkout}" GIT_DIR="${checkout}/.git" GIT_WORK_TREE="${checkout}"
prompt_in "${scratch_directory}"
expect "an inherited pin is cleared outside the checkout" \
    test -z "${GIT_DIR:-}${GIT_WORK_TREE:-}${DEVJAIL_GIT_PIN:-}"

cd "${checkout}"
set +o errexit
(exit 3)
__devjail_pin_git
hook_status=$?
set -o errexit
expect "the guard keeps the command's exit status for the prompt" test "${hook_status}" = 3

# Made with the pin cleared: git init under a pinned GIT_DIR would reinitialise
# the outer repository instead.
inner_checkout="${checkout}/inner"
cd "${scratch_directory}"
__devjail_pin_git
git init --quiet "${inner_checkout}"
printf '%s\n' "${inner_checkout}" >>"${checkouts_file}"
prompt_in "${inner_checkout}"
expect "a listed checkout inside another pins to the inner one" \
    test "${GIT_DIR:-}" = "${inner_checkout}/.git"

ln --symbolic "${nested_repository}" "${scratch_directory}/link-to-nested"
prompt_in "${scratch_directory}/link-to-nested"
expect "a symlink into the checkout still pins, by the real path" \
    test "${GIT_DIR:-}" = "${checkout}/.git"
cd "${scratch_directory}"
__devjail_pin_git

# --- Submodules -----------------------------------------------------------------
# A checkout of its own, so the scan's checks below keep theirs. What the box
# can do: a nested repository with the canary in its config, and a gitlink for
# it in the index, which it writes when it stages. No .gitmodules needed.

submodule_checkout="${scratch_directory}/with-submodule"
git init --quiet "${submodule_checkout}"
git -C "${submodule_checkout}" commit --quiet --allow-empty --message init
planted_submodule="${submodule_checkout}/sub"
git init --quiet "${planted_submodule}"
git -C "${planted_submodule}" commit --quiet --allow-empty --message sub
git -C "${submodule_checkout}" update-index --add --cacheinfo "160000,$(git -C "${planted_submodule}" rev-parse HEAD),sub"
git -C "${planted_submodule}" config core.fsmonitor "${canary_script}"
printf '%s\n' "${submodule_checkout}" >>"${checkouts_file}"

expect "without the guard, git status in a checkout runs a planted submodule's fsmonitor" \
    fires "${submodule_checkout}" git --no-optional-locks status
expect "the pin alone doesn't stop it (why the guard has settings)" \
    fires "${submodule_checkout}" env GIT_DIR="${submodule_checkout}/.git" GIT_WORK_TREE="${submodule_checkout}" git --no-optional-locks status

# Two entries of my own, which the settings go after and leave in place.
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=user.name GIT_CONFIG_VALUE_0=mine GIT_CONFIG_KEY_1=color.ui GIT_CONFIG_VALUE_1=never
prompt_in "${submodule_checkout}"
expect "pinned, the settings come after my own entries" \
    test "${DEVJAIL_GIT_CONFIG_BASE:-}" = 2 -a "${GIT_CONFIG_COUNT}" = $((2 + ${#DEVJAIL_GIT_SETTINGS[@]})) -a "${GIT_CONFIG_KEY_2:-}" = diff.ignoreSubmodules
expect "pinned, git sees my own entries and the guard's" \
    test "$(git config user.name)/$(git config diff.ignoreSubmodules)/$(git config core.hooksPath)" = mine/dirty//dev/null
for git_command in "status" "diff" "diff --cached" "log -p -1"; do
    # shellcheck disable=SC2086
    expect "with the guard, git ${git_command} leaves the submodule's canary quiet" \
        quiet "${submodule_checkout}" git --no-optional-locks ${git_command}
done
expect "with the guard, git status from the submodule's folder leaves it quiet" \
    quiet "${planted_submodule}" git --no-optional-locks status
# Without the pin, which would point -C's commit at the outer repository.
env --unset GIT_DIR --unset GIT_WORK_TREE git -C "${planted_submodule}" -c core.fsmonitor=false commit --quiet --allow-empty --message moved
expect "with the guard, a moved submodule commit still shows" \
    grep --quiet ' sub$' <<<"$(cd "${submodule_checkout}" && git --no-optional-locks status --short 2>/dev/null)"
expect "and that check left the canary quiet" test ! -s "${canary_log}"

prompt_in "${submodule_checkout}"
expect "a second prompt in the checkout adds the settings once" \
    test "${GIT_CONFIG_COUNT}" = $((2 + ${#DEVJAIL_GIT_SETTINGS[@]}))

# A shell started from here inherits pin and settings, and takes them off.
inherited_environment="$(cd "${scratch_directory}" &&
    bash -c 'source "$1"; __devjail_pin_git; printf "%s/%s/%s/%s" "${GIT_CONFIG_COUNT:-}" "${GIT_CONFIG_KEY_2:-none}" "${DEVJAIL_GIT_CONFIG_BASE:-none}" "${GIT_DIR:-none}"' bash "${guard_file}")"
expect "an inherited pin's settings are taken off outside, mine kept" \
    test "${inherited_environment}" = 2/none/none/none

prompt_in "${scratch_directory}"
expect "outside the checkout, the settings go and mine stay" \
    test "${GIT_CONFIG_COUNT:-}" = 2 -a -z "${GIT_CONFIG_KEY_2:-}${DEVJAIL_GIT_CONFIG_BASE:-}" -a "${GIT_CONFIG_KEY_1:-}" = color.ui
unset GIT_CONFIG_COUNT GIT_CONFIG_KEY_0 GIT_CONFIG_VALUE_0 GIT_CONFIG_KEY_1 GIT_CONFIG_VALUE_1

prompt_in "${submodule_checkout}"
prompt_in "${scratch_directory}"
expect "without entries of my own, GIT_CONFIG_COUNT goes entirely" \
    test -z "${GIT_CONFIG_COUNT+set}${GIT_CONFIG_KEY_0:-}"

# shellcheck source=../host-shell.bash
source "${guard_file}"
expect "sourced twice, the guard is in PROMPT_COMMAND once" \
    test "$(printf '%s\n' "${PROMPT_COMMAND[@]}" | grep --count --line-regexp __devjail_pin_git)" = 1

# --- In a real interactive bash ---------------------------------------------
# bash runs PROMPT_COMMAND itself before reading each line, with the guard
# sourced as from ~/.bashrc. Input from a pipe, as there's no terminal.

interactive_output="$(cd "${nested_repository}" &&
    printf ': >"%s"; git --no-optional-locks status >/dev/null 2>&1; printf "pin=%%s\\n" "${GIT_DIR:-none}"\nexit\n' "${canary_log}" |
    bash --noprofile --rcfile "${guard_file}" -i 2>/dev/null)" || true
expect "an interactive bash pins at its first prompt" \
    grep --quiet --fixed-strings "pin=${checkout}/.git" <<<"${interactive_output}"
expect "an interactive bash's git status leaves the canary quiet" \
    test ! -s "${canary_log}"

# As ~/.bashrc loads it: eval of what the launcher prints.
init_output="$(bash "${launcher_file}" init bash)"
expect "launcher.sh init bash prints the guard file" \
    test "${init_output}" = "$(cat "${guard_file}")"
expect "launcher.sh init refuses another shell" \
    bash -c '! bash "$1" init zsh >/dev/null 2>&1' bash "${launcher_file}"
init_rcfile="${scratch_directory}/init-bashrc"
printf 'eval "$(bash %q init bash)"\n' "${launcher_file}" >"${init_rcfile}"
interactive_output="$(cd "${planted_submodule}" &&
    printf ': >"%s"; git --no-optional-locks status >/dev/null 2>&1; printf "pin=%%s\\n" "${GIT_DIR:-none}"\nexit\n' "${canary_log}" |
    bash --noprofile --rcfile "${init_rcfile}" -i 2>/dev/null)" || true
expect "an interactive bash with init bash pins at its first prompt" \
    grep --quiet --fixed-strings "pin=${submodule_checkout}/.git" <<<"${interactive_output}"
expect "an interactive bash with init bash leaves the submodule's canary quiet" \
    test ! -s "${canary_log}"

# --- The launcher's scan ------------------------------------------------------
# warn_about_checkout, taken from the launcher as it is, with what it uses.

scan_function="$(sed --quiet '/^warn_about_checkout() {/,/^}/p' "${launcher_file}")"
expect "launcher.sh has warn_about_checkout" test -n "${scan_function}"
say() { printf 'devjail: %s\n' "$1" >&2; }
eval "${scan_function}"
# Read by the function, which shellcheck can't see through eval.
# shellcheck disable=SC2034
project_root="${checkout}"
# shellcheck disable=SC2034
git_directory="${checkout}/.git"

clean_checkout="${scratch_directory}/clean"
git init --quiet "${clean_checkout}"
printf 'x\n' >"${clean_checkout}/tracked"
git -C "${clean_checkout}" add tracked
expect "the scan says nothing about a clean checkout" \
    test -z "$(project_root="${clean_checkout}" git_directory="${clean_checkout}/.git" warn_about_checkout 2>&1)"

mkdir --parents "${checkout}/vendored" "${checkout}/lone-head"
printf 'gitdir: ../.git/modules/vendored\n' >"${checkout}/vendored/.git"
printf 'ref: refs/heads/main\n' >"${checkout}/lone-head/HEAD"
printf 'x\n' >"${checkout}/hidden-change"
printf 'y\n' >"${checkout}/assumed"
git -C "${checkout}" add hidden-change assumed
git -C "${checkout}" update-index --skip-worktree hidden-change
git -C "${checkout}" update-index --assume-unchanged assumed
scan_output="$(warn_about_checkout 2>&1)"
for expected_line in "  ${nested_repository}/.git" "  ${bare_repository}" "  ${checkout}/vendored/.git" "  ${inner_checkout}/.git" "  S hidden-change" "  h assumed"; do
    expect "the scan reports '${expected_line#  }'" \
        grep --quiet --fixed-strings --line-regexp -- "${expected_line}" <<<"${scan_output}"
done
expect "the scan leaves a lone HEAD out" \
    test "$(grep --count --fixed-strings 'lone-head' <<<"${scan_output}")" = 0

printf '\n%d passed, %d failed\n' "${pass_count}" "${fail_count}"
((fail_count == 0))
