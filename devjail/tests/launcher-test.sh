#!/usr/bin/env bash
#
# Tests the launcher as a whole and from the outside, by its command line, its
# output and what it asks of podman, nix, sudo and tmux, which are stand-ins
# (stand-ins/). It knows nothing of how the launcher is written, so any
# launcher with the same command line can take the test.
#
# The stand-in podman runs the box's commands for real, without the walls: so
# this tests what the launcher does and asks for, and image-test.sh, in a
# real box, whether that holds.
#
# - Refusals before any box: no checkout, the home directory, refusePaths,
#   a worktree, no lock, core.hooksPath into the project, a commondir that
#   points elsewhere, settings and a devcontainer.json it can't read; and wrong
#   usage.
# - lock and unlock; remove, with its question and --yes.
# - Python modules planted in the checkout, which no launcher may import.
# - A start: the exact podman run arguments, the names of the box and its
#   volume, activate, the self-check, the memory limit, the /nix image built
#   once. A command's arguments, input, output, folder and status; a shell.
# - Joining a box, and the last one out stopping it.
# - Signals: a closed pane, a killed launcher, Ctrl+C before the first shell
#   and during a command.
# - The scan for what a box left in the checkout.
# - The tmux pane's mark, also after a signal, and the popup.
#
# Usage:
#   launcher-test.sh [launcher]
#
#   The launcher is an executable file; by default launcher/devjail.py in
#   the folder above this one. One that runs from its source: the package puts
#   its own lsattr and chattr before the stand-ins. Needs Python, bash, git, jq,
#   coreutils, findutils, grep, sed and util-linux (setsid, script); no podman,
#   network or root, and won't work as root, for whom nothing is read-only. Runs
#   as devjail's flake check devjail-launcher too (tests/checks.nix).
#
# Environment:
#   TMPDIR - where its scratch files go, removed at the exit.
#
# Outputs:
#   One line per check (PASS or FAIL), a FAIL with the launcher's last words,
#   and a summary.
#
# Returns:
#   0 when every check passed, 1 when any failed, 2 on wrong usage.

# The commands for the box and the conditions given to eval are in single
# quotes on purpose: they expand there, not here.
# shellcheck disable=SC2016
set -o errexit -o nounset -o pipefail

if (($# > 1)); then
    sed --quiet '/^# Usage:/,/^# Environment:/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//' >&2
    exit 2
fi
tests_folder="$(realpath "$(dirname "${BASH_SOURCE[0]}")")"
launcher_file="$(realpath "${1:-${tests_folder}/../launcher/devjail.py}")"

# No launcher here may wait for input that isn't meant for it.
exec </dev/null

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

# PASS when the condition's command succeeds, else FAIL, with the end of the
# last launcher's output.
expect() {
    local message="$1"
    shift
    if "$@"; then
        record PASS "${message}"
        return 0
    fi
    record FAIL "${message}"
    printf '       status %s; the end of its output:\n' "${launcher_status:-none}"
    tail --quiet --lines 8 "${launcher_output}" "${launcher_messages}" | sed 's/^/       /'
}

# --- A scratch world --------------------------------------------------------
# Its own HOME, XDG folders, global git config and TMPDIR, so nothing of the
# user's takes part, and what a launcher leaves behind shows. What the test
# removes is named from scratch_directory, never through those variables.

scratch_directory="$(realpath "$(mktemp --directory --tmpdir devjail-launcher-test.XXXXXX)")"
test_home="${scratch_directory}/home"
launcher_temp="${scratch_directory}/tmp"
settings_file="${scratch_directory}/config/devjail/settings.json"
export HOME="${test_home}"
export XDG_CONFIG_HOME="${scratch_directory}/config"
export XDG_STATE_HOME="${scratch_directory}/state"
export TMPDIR="${launcher_temp}"
export GIT_CONFIG_GLOBAL="${scratch_directory}/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_WORK_TREE GIT_CONFIG_COUNT DEVJAIL_GIT_PIN DEVJAIL_GIT_CONFIG_BASE
unset DEVJAIL_NIX_IMAGE TMUX TMUX_PANE
projects="${scratch_directory}/projects"
mkdir --parents "${test_home}" "${settings_file%/*}" "${launcher_temp}" "${projects}"
printf '[user]\n\tname = test\n\temail = test@example.invalid\n[init]\n\tdefaultBranch = main\n' >"${GIT_CONFIG_GLOBAL}"

export PATH="${tests_folder}/stand-ins:${PATH}"
stand_in_state="${scratch_directory}/stand-ins"
export STAND_IN_STATE="${stand_in_state}"
mkdir --parents "${stand_in_state}"/{boxes,volumes,labels}
calls_log="${stand_in_state}/calls.log"
: >"${calls_log}"
: >"${stand_in_state}/images"
: >"${stand_in_state}/immutable-files"
nix_image="localhost/devjail-nix:tag"
printf '#!/bin/sh\necho %s\n' "${nix_image}" >"${stand_in_state}/image-stream"
chmod +x "${stand_in_state}/image-stream"
box_home="${scratch_directory}/box-home"
mkdir "${box_home}"
printf 'boxuser\n' >"${stand_in_state}/labels/devjail.user"
printf '%s\n' "${box_home}" >"${stand_in_state}/labels/devjail.home"
printf '%s\n' "${tests_folder}/stand-ins" >"${stand_in_state}/labels/devjail.activation-package"
printf '/image/nix\n' >"${stand_in_state}/labels/devjail.nix"

checkouts_file="${XDG_STATE_HOME}/devjail/checkouts"
exit_watch_log="${XDG_STATE_HOME}/devjail/exit-watch.log"

# True once the last check ran: a launcher broken badly enough also breaks
# what the test does between its checks, which then ends it.
test_finished=false
clean_up() {
    set +o errexit
    if [[ ${test_finished} == false ]]; then
        printf '\nstopped before the end, after %d passed, %d failed; the last launchers said:\n' "${pass_count}" "${fail_count}"
        tail --quiet --lines 8 "${launcher_messages}" "${background_messages}" "${exit_watch_log}" 2>/dev/null | sed 's/^/       /'
    fi
    # Boxes a failed check left: their processes would outlive the test.
    local box_folder
    for box_folder in "${stand_in_state}"/boxes/*; do
        [[ ! -d ${box_folder} ]] || podman stop "${box_folder##*/}"
    done
    # A checkout locked by the stand-in has a read-only config, no more.
    rm --recursive --force "${scratch_directory}"
}
trap clean_up EXIT

write_settings() {
    printf '%s\n' "$1" >"${settings_file}"
}
usual_settings='{"nixImage": "flake#image", "defaultImage": "base:1", "refusePaths": ["~/refused"], "memoryLimit": "3g"}'
write_settings "${usual_settings}"

# --- Running the launcher ------------------------------------------------------

launcher_output="${scratch_directory}/launcher-output"
launcher_messages="${scratch_directory}/launcher-messages"
: >"${launcher_output}"
: >"${launcher_messages}"
launcher_status=""

# Runs the launcher in a folder, with this call's stdin. Leaves its stdout in
# launcher_output, its stderr in launcher_messages, its exit status in
# launcher_status, and only its own calls in calls_log. In a session of its
# own, so without a terminal, also when the test has one: a question then
# finds nobody to answer.
run_launcher() {
    local start_folder="$1"
    shift
    : >"${calls_log}"
    launcher_status=0
    (cd "${start_folder}" && exec setsid --fork --wait "${launcher_file}" "$@") \
        >"${launcher_output}" 2>"${launcher_messages}" || launcher_status=$?
}

# Runs a shell command line in a folder, with a pseudo-terminal from
# script(1). It gets the launcher and the checkout as variables.
run_in_terminal() {
    : >"${calls_log}"
    launcher_status=0
    (cd "$1" && launcher_file="${launcher_file}" checkout="${checkout}" TERM=xterm-test \
        script --quiet --return --command "$2" /dev/null) \
        >"${launcher_output}" 2>"${launcher_messages}" || launcher_status=$?
}

# Starts the launcher in the background, as the leader of a process group (its
# id is background_pid), as an interactive shell in a pane starts it. Its
# messages aren't run_launcher's, so one can join the other. A mark in its
# environment, which its exit watch inherits and the box doesn't, tells what's
# left of it.
background_messages="${scratch_directory}/background-messages"
background_mark=0
start_launcher() {
    local start_folder="$1"
    shift
    background_mark=$((background_mark + 1))
    set -o monitor
    (cd "${start_folder}" && DEVJAIL_TEST_LAUNCHER="${background_mark}" exec "${launcher_file}" "$@") \
        >/dev/null 2>"${background_messages}" &
    background_pid=$!
    set +o monitor
}
# Whether nothing with the background launcher's mark runs any more.
background_is_gone() {
    ! grep --quiet --null-data --fixed-strings --line-regexp --no-messages -- \
        "DEVJAIL_TEST_LAUNCHER=${background_mark}" /proc/[0-9]*/environ
}
# Waits for it to end, and leaves its status in background_status, which the
# conditions given to eval read, where shellcheck doesn't look. Then for its
# exit watch: one that's still counting shells takes the next check's box,
# which has none until it's set up, for an empty one and stops it (seen
# 2026-12-28).
# shellcheck disable=SC2034
wait_for_launcher() {
    background_status=0
    # stderr off: bash reports a job ended by a signal there.
    wait "${background_pid}" 2>/dev/null || background_status=$?
    wait_until background_is_gone || true
}

# Waits up to 10 s for a command to succeed.
wait_until() {
    local wait_round
    for ((wait_round = 0; wait_round < 200; wait_round++)); do
        ! "$@" || return 0
        sleep 0.05
    done
    return 1
}

messages_have() {
    grep --quiet --fixed-strings -- "$1" "${launcher_messages}"
}
called() {
    grep --quiet --fixed-strings --line-regexp -- "$1" "${calls_log}"
}
# Whether any call starts with this pattern.
called_any() {
    grep --quiet "^$1" "${calls_log}"
}

# Makes a checkout with one commit, and sets checkout to its path.
make_checkout() {
    checkout="${projects}/$1"
    git init --quiet "${checkout}"
    printf 'first line\n' >"${checkout}/README"
    git -C "${checkout}" add README
    git -C "${checkout}" commit --quiet --message "First commit"
}
# The same, locked, so a box starts there. By the stand-in, not the launcher,
# so a broken lock fails its own checks only.
make_locked_checkout() {
    make_checkout "$1"
    chattr +i "${checkout}/.git/config"
}

# The box's name for a checkout, as existing home volumes have it: bytes
# other than letters, digits, _ . and - become a dash each, then a hash of the
# whole path. The readable part is given by the caller, so it's written out
# where it's odd.
box_name_for() {
    local readable_name="$1"
    local checkout_path="$2"
    printf 'devjail-%s-%s' "${readable_name}" "$(printf '%s' "${checkout_path}" | sha256sum | cut --characters 1-8)"
}
box_runs() {
    [[ -d ${stand_in_state}/boxes/$1 ]]
}
no_box_runs() {
    [[ -z "$(ls "${stand_in_state}/boxes")" ]]
}
# Whether a process whose command line ends in these words runs in the box.
runs_in_box() {
    local box_name="$1"
    local process_arguments="$2"
    local process_listing
    # Not a pipe: grep ends at its first match, and pipefail would take
    # podman's broken pipe for a process that isn't there.
    process_listing="$(podman top "${box_name}" pid pgid args 2>/dev/null)" || return 1
    grep --quiet " ${process_arguments} *\$" <<<"${process_listing}"
}

# PASS when the launcher, run in the folder with the rest as its arguments,
# refuses with status 1 for the reason given, and starts no box.
expect_refusal() {
    local message="$1"
    # Read in the condition given to eval, where shellcheck doesn't look.
    # shellcheck disable=SC2034
    local reason="$2"
    shift 2
    run_launcher "$@"
    expect "${message}" eval 'test "${launcher_status}" = 1 && messages_have "${reason}" && ! called_any "podman run"'
}

# --- Usage --------------------------------------------------------------------

run_launcher "${projects}" --help
expect "--help shows the usage, on stdout" \
    eval 'test "${launcher_status}" = 0 && grep --quiet "devjail -- <command>" "${launcher_output}" && test ! -s "${launcher_messages}"'
# In any case, as argparse writes "usage:".
messages_have_usage() {
    grep --quiet --ignore-case "^usage:" "${launcher_messages}"
}
for wrong_arguments in "nonsense" "--nonsense" "lock one two" "unlock one two"; do
    # shellcheck disable=SC2086 # one argument a word
    run_launcher "${projects}" ${wrong_arguments}
    expect "wrong usage gives 2 and the usage on stderr: devjail ${wrong_arguments}" \
        eval 'test "${launcher_status}" = 2 && messages_have_usage && test ! -s "${launcher_output}"'
done
run_launcher "${projects}" --
expect "devjail -- without a command gives 2" \
    eval 'test "${launcher_status}" = 2 && messages_have "needs a command"'

# --- Refusals before any box ----------------------------------------------------

expect_refusal "refuses outside a git checkout" "not in a git checkout" "${projects}" -- true

# A bare layout a box planted, which git's own discovery would take.
git init --quiet --bare "${projects}/bare"
expect_refusal "refuses a bare repository" "not in a git checkout" "${projects}/bare" -- true

make_checkout main-checkout
main_checkout="${checkout}"
main_config="${main_checkout}/.git/config"
expect_refusal "refuses a checkout that isn't locked, and names the command" \
    "devjail lock ${main_checkout}" "${main_checkout}" -- true

# A locked checkout for the refusals below, so each is refused for its own
# reason, and one check that nothing else is wrong with it.
make_locked_checkout refusals
refusals_checkout="${checkout}"
run_launcher "${refusals_checkout}" -- true
expect "starts a box in a locked checkout" test "${launcher_status}" = 0

git init --quiet "${test_home}"
mkdir "${test_home}/folder"
expect_refusal "refuses the home directory" "won't mount" "${test_home}" -- true
expect_refusal "refuses the home directory from a folder in it" "won't mount" "${test_home}/folder" -- true
rm --recursive --force "${scratch_directory}/home/.git"

make_locked_checkout to-refuse
mkdir "${test_home}/refused"
mv "${checkout}" "${test_home}/refused/work"
chattr +i "${test_home}/refused/work/.git/config"
expect_refusal "refuses a checkout under a path in refusePaths, with its ~" "refusePaths" "${test_home}/refused/work" -- true
ln --symbolic "${test_home}/refused/work" "${projects}/link-to-refused"
expect_refusal "refuses it through a symlink from elsewhere" "refusePaths" "${projects}/link-to-refused" -- true
write_settings "$(jq --arg refused "${refusals_checkout}" '.refusePaths = [$refused]' <<<"${usual_settings}")"
expect_refusal "refuses a checkout that is itself in refusePaths" "refusePaths" "${refusals_checkout}" -- true
write_settings "$(jq --arg refused "${refusals_checkout%s}" '.refusePaths = [$refused]' <<<"${usual_settings}")"
run_launcher "${refusals_checkout}" -- true
expect "a folder whose name only starts like a refused path gets a box" test "${launcher_status}" = 0
write_settings "${usual_settings}"

git -C "${main_checkout}" worktree add --quiet "${projects}/worktree"
expect_refusal "refuses a worktree, whose .git is a file" "isn't a folder" "${projects}/worktree" -- true
make_locked_checkout git-elsewhere
mv "${checkout}/.git" "${projects}/moved-git"
ln --symbolic "${projects}/moved-git" "${checkout}/.git"
expect_refusal "refuses a .git that's a symlink" "isn't a folder" "${checkout}" -- true
# mkdir, as git init would do for any other name: the stand-ins' list of
# immutable files has a line per file too, so this one stays unlocked. The
# launcher looks at the path first.
make_checkout $'new\nline'
expect_refusal "refuses a path with a newline, which the list of checkouts can't hold" "newline" "${checkout}" -- true

# In the global config, where the flag on the checkout's own doesn't matter.
for hooks_path in ".githooks" "${refusals_checkout}/.githooks" "${refusals_checkout}" "../refusals/hooks"; do
    git config --global core.hooksPath "${hooks_path}"
    expect_refusal "refuses core.hooksPath in the project: ${hooks_path/#${projects}/…}" \
        "core.hooksPath points into the project" "${refusals_checkout}" -- true
done
# The tilde is git's and the launcher's to expand.
# shellcheck disable=SC2088
for hooks_path in "~/hooks" "${refusals_checkout}-hooks"; do
    git config --global core.hooksPath "${hooks_path}"
    run_launcher "${refusals_checkout}" -- true
    expect "core.hooksPath elsewhere is fine: ${hooks_path/#${projects}/…}" test "${launcher_status}" = 0
done
git config --global --unset core.hooksPath

# At a real repository, as git itself gives up on one that isn't there.
printf '%s\n' "${main_checkout}/.git" >"${refusals_checkout}/.git/commondir"
expect_refusal "refuses a commondir that points elsewhere" "points git at ${main_checkout}/.git" "${refusals_checkout}" -- true
printf '.\n' >"${refusals_checkout}/.git/commondir"

write_settings '["not an object"]'
expect_refusal "refuses settings that aren't an object" "isn't a JSON object" "${refusals_checkout}" -- true
write_settings '{"memoryLimit": "3g"}'
expect_refusal "refuses settings without a nixImage" "no /nix image" "${refusals_checkout}" -- true
rm "${settings_file}"
expect_refusal "refuses without settings and DEVJAIL_NIX_IMAGE" "no /nix image" "${refusals_checkout}" -- true
for memory_reserve in '"six"' '-1' '1.5'; do
    write_settings "{\"nixImage\": \"flake#image\", \"hostMemoryReserveGiB\": ${memory_reserve}}"
    expect_refusal "refuses a hostMemoryReserveGiB of ${memory_reserve}" "whole number" "${refusals_checkout}" -- true
done
write_settings '{"nixImage": "flake#image", "hostMemoryReserveGiB": 100000}'
expect_refusal "refuses a reserve that leaves the box too little" "under 2 GiB" "${refusals_checkout}" -- true
write_settings '{"nixImage": "flake#other", "memoryLimit": "3g"}'
expect_refusal "refuses a nixImage nix can't evaluate" "evaluating flake#other failed" "${refusals_checkout}" -- true
write_settings "${usual_settings}"

mkdir "${refusals_checkout}/.devcontainer"
devcontainer_file="${refusals_checkout}/.devcontainer/devcontainer.json"
printf '{\n  // a comment\n  "image": "project:1"\n}\n' >"${devcontainer_file}"
expect_refusal "refuses a devcontainer.json with comments" "isn't plain JSON" "${refusals_checkout}" -- true
printf '{"build": {"dockerfile": "Dockerfile"}}\n' >"${devcontainer_file}"
expect_refusal "refuses a devcontainer.json without an image" "has no image" "${refusals_checkout}" -- true

touch "${stand_in_state}/run-fails"
printf '{"image": "project:1"}\n' >"${devcontainer_file}"
run_launcher "${refusals_checkout}" -- true
expect "a podman run that fails ends the launcher with 1" \
    eval 'test "${launcher_status}" = 1 && messages_have "podman run failed"'
rm "${stand_in_state}/run-fails"
expect "no refusal left a box" no_box_runs

# --- lock and unlock ------------------------------------------------------------

mkdir "${main_checkout}/folder"
run_launcher "${main_checkout}/folder" lock
expect "lock, from a folder in the checkout, sets the flag as root" \
    eval 'test "${launcher_status}" = 0 && called "sudo chattr +i ${main_config}"'
run_launcher "${projects}" lock "${main_checkout}"
expect "lock on a locked checkout, given by its folder, changes nothing" \
    eval 'test "${launcher_status}" = 0 && messages_have "immutable already" && ! called_any sudo'
run_launcher "${projects}" unlock "${main_checkout}"
expect "unlock takes the flag off as root" \
    eval 'test "${launcher_status}" = 0 && called "sudo chattr -i ${main_config}"'
expect_refusal "no box starts after unlock" "isn't immutable" "${main_checkout}" -- true
run_launcher "${main_checkout}" unlock
expect "unlock on an unlocked checkout changes nothing" \
    eval 'test "${launcher_status}" = 0 && messages_have "nothing to unlock" && ! called_any sudo'
run_launcher "${main_checkout}" lock
run_launcher "${main_checkout}" -- true
expect "a box starts again after lock" test "${launcher_status}" = 0
expect_refusal "lock refuses a folder that isn't there" "${projects}/missing" "${projects}" lock "${projects}/missing"
expect_refusal "lock refuses outside a checkout" "not in a git checkout" "${projects}" lock
expect_refusal "lock refuses a worktree" "isn't a folder" "${projects}" lock "${projects}/worktree"

# --- What the launcher itself loads -----------------------------------------------

planted_module_ran="${scratch_directory}/planted-module-ran"
# Plants a canary in the checkout for each module a launcher in Python could
# import, as an agent in the box could: run on the host, it would be outside
# the box.
plant_python_modules() {
    local module_name
    for module_name in argparse collections contextlib gettext hashlib itertools json logging main pathlib \
        re settings shutil signal sitecustomize subprocess tempfile typing usercustomize; do
        printf 'open("%s", "a").write(__name__ + "\\n")\n' "${planted_module_ran}" >"${checkout}/${module_name}.py"
    done
}
# PASS when the launcher, run in the checkout with a PYTHONPATH that points
# there, works and runs none of them. A port without python3's -I does
# (tried 2026-12-29).
expect_no_planted_module() {
    local message="$1"
    shift
    PYTHONPATH="${checkout}" run_launcher "${checkout}" "$@"
    expect "${message}" eval 'test "${launcher_status}" = 0 && test ! -e "${planted_module_ran}"'
}

make_locked_checkout planted-modules
plant_python_modules
expect_no_planted_module "a start runs no Python module planted in the checkout" -- true
expect_no_planted_module "and init bash, which every host shell runs, neither" init bash

# --- A start --------------------------------------------------------------------

# A name with a space and an é, which becomes two dashes, one a byte: a box
# and a volume that existing checkouts have by that name.
make_locked_checkout "prójéct one.two_3"
start_checkout="${checkout}"
box_name="$(box_name_for "pr--j--ct-one.two_3" "${start_checkout}")"
mkdir "${start_checkout}/.devcontainer"
printf '{"image": "project:1", "containerEnv": {"FIRST": "a value", "SECOND": "b=c"}, "postCreateCommand": "touch planted"}\n' \
    >"${start_checkout}/.devcontainer/devcontainer.json"
: >"${stand_in_state}/images"
run_launcher "${start_checkout}" -- true

# All of podman run's arguments, in order: what the box is made of. A change
# to them is a change to the box's walls, so it's to be made here too.
git_directory="${start_checkout}/.git"
expected_arguments=(
    --detach
    --rm
    --name "${box_name}"
    --hostname "${box_name}"
    --userns keep-id
    --user "$(id --user):$(id --group)"
    --cap-drop all
    --security-opt no-new-privileges
    --memory 3g
    --memory-swap 3g
    --pids-limit 2048
    --no-hosts
    --mount "type=image,source=${nix_image},destination=/nix,subpath=/nix,rw=true"
    --volume "${box_name}-home:${box_home}:nocopy"
    --mount "type=bind,source=${start_checkout},target=${start_checkout}"
    --mount "type=bind,source=${git_directory},target=${git_directory}"
    --mount "type=bind,source=${git_directory}/hooks,target=${git_directory}/hooks,readonly=true"
    --mount "type=bind,source=${git_directory}/info,target=${git_directory}/info,readonly=true"
    --mount "type=bind,source=${git_directory}/commondir,target=${git_directory}/commondir,readonly=true"
    --env USER=boxuser
    --env "HOME=${box_home}"
    --env NIX_REMOTE=local
    --env GIT_CONFIG_COUNT=1
    --env GIT_CONFIG_KEY_0=branch.autoSetupMerge
    --env GIT_CONFIG_VALUE_0=false
    --env "FIRST=a value"
    --env SECOND=b=c
    --workdir "${start_checkout}"
    --entrypoint sleep
    project:1
    infinity
)
arguments_difference="${scratch_directory}/arguments-difference"
if diff --unified=0 <(printf '%s\n' "${expected_arguments[@]}") "${stand_in_state}/run-arguments" >"${arguments_difference}"; then
    record PASS "podman run gets exactly the arguments the box is made of"
else
    record FAIL "podman run gets other arguments (- expected, + given):"
    sed 's/^/       /' "${arguments_difference}"
fi
expect "the /nix image is built and loaded when podman doesn't have it" \
    eval 'called_any "nix .*build" && called "podman load"'
expect "activate runs with the image's nix first on PATH" called "activate with /image/nix/bin"
expect "a postCreateCommand is warned about, and not run" \
    eval 'messages_have "postCreateCommand" && test ! -e "${start_checkout}/planted"'
expect "a missing commondir is written, pointing at .git itself" test "$(cat "${git_directory}/commondir")" = .
expect "the box stops when its only command ends, and its volume stays" \
    eval 'no_box_runs && test -e "${stand_in_state}/volumes/${box_name}-home"'
expect "activate's log is gone" test -z "$(ls "${launcher_temp}")"

run_launcher "${start_checkout}" -- true
expect "a second start builds nothing" \
    eval 'test "${launcher_status}" = 0 && ! called_any "nix .*build" && ! called "podman load"'
expect "the checkout is listed once" \
    test "$(grep --count --fixed-strings --line-regexp "${start_checkout}" "${checkouts_file}")" = 1

DEVJAIL_NIX_IMAGE="flake#other" run_launcher "${start_checkout}" -- true
expect "DEVJAIL_NIX_IMAGE goes before the settings' nixImage" \
    eval 'test "${launcher_status}" = 1 && messages_have "evaluating flake#other"'

run_launcher "${main_checkout}" -- true
expect "without a devcontainer.json, the box runs on defaultImage" \
    grep --quiet --line-regexp base:1 "${stand_in_state}/run-arguments"
write_settings '{"nixImage": "flake#image", "hostMemoryReserveGiB": 0}'
run_launcher "${main_checkout}" -- true
expect "without defaultImage, it runs on Ubuntu" \
    grep --quiet --line-regexp docker.io/library/ubuntu:24.04 "${stand_in_state}/run-arguments"
host_memory_kib="$(sed --quiet 's/^MemTotal: *\([0-9]*\) kB$/\1/p' /proc/meminfo)"
expect "without memoryLimit, the box gets the host's memory but the reserve" \
    test "$(grep --count --line-regexp "${host_memory_kib}k" "${stand_in_state}/run-arguments")" = 2
write_settings "${usual_settings}"

# Its own TMPDIR, as the log stays there for the user to read.
touch "${stand_in_state}/activate-fails"
mkdir "${scratch_directory}/kept-log"
TMPDIR="${scratch_directory}/kept-log" run_launcher "${main_checkout}" -- touch "${scratch_directory}/ran"
expect "a failing activate stops the box, says why, and keeps its log" \
    eval 'test "${launcher_status}" = 1 && no_box_runs && messages_have "an existing file is in the way" &&
        test ! -e "${scratch_directory}/ran" && grep --quiet "in the way" "${scratch_directory}/kept-log"/*'
rm "${stand_in_state}/activate-fails"

# What the self-check must catch, each from a box set up wrong.
expect_failed_self_check() {
    local message="$1"
    # shellcheck disable=SC2034 # read in the condition given to eval
    local reason="$2"
    run_launcher "${main_checkout}" -- touch "${scratch_directory}/ran"
    expect "the self-check stops a box ${message}" \
        eval 'test "${launcher_status}" = 1 && no_box_runs && messages_have "self-check failed" &&
            messages_have "${reason}" && test ! -e "${scratch_directory}/ran"'
}
printf '0\n' >"${stand_in_state}/store-owner"
expect_failed_self_check "whose user doesn't own the store" "doesn't own /nix/store"
rm "${stand_in_state}/store-owner"
for socket_path in /var/run/docker.sock /run/docker.sock /run/podman/podman.sock "/run/user/$(id --user)/podman/podman.sock"; do
    printf '%s\n' "${socket_path}" >"${stand_in_state}/box-paths"
    expect_failed_self_check "with ${socket_path} in it" "${socket_path} is in the box"
done
rm "${stand_in_state}/box-paths"
chmod u+w "${main_config}"
expect_failed_self_check "that can write .git/config" "${main_config} is writable"
chmod a-w "${main_config}"

# --- A command and a shell ------------------------------------------------------

run_launcher "${main_checkout}/folder" -- bash -c 'printf "%s|" "$@"; pwd; exit 3' bash "two words" "" '$HOME "quoted"' $'a\nb' --
expect "a command gets its arguments as they are, in the current folder" \
    test "$(cat "${launcher_output}")" = $'two words||$HOME "quoted"|a\nb|--|'"${main_checkout}/folder"
expect "and passes its status on" test "${launcher_status}" = 3
printf 'export FROM_PROFILE=yes\n' >"${box_home}/.bash_profile"
run_launcher "${main_checkout}" -- printenv FROM_PROFILE
expect "a command runs in a login shell's environment" test "$(cat "${launcher_output}")" = yes
run_launcher "${main_checkout}" -- wc --lines <<<$'one\ntwo'
expect "a command reads the launcher's stdin, and its output stays clean" test "$(cat "${launcher_output}")" = 2
expect "a command without a terminal gets none in the box" \
    eval 'called_any "podman exec --interactive --workdir ${main_checkout} " && ! called_any "podman exec.* --tty"'

run_in_terminal "${main_checkout}" '"${launcher_file}" -- true'
expect "a command with a terminal gets one in the box" \
    called_any "podman exec --interactive --workdir ${main_checkout} --tty --env TERM=xterm-test "

ln --symbolic "${main_checkout}/folder" "${projects}/link-to-folder"
run_launcher "${projects}/link-to-folder" <<<$'pwd\nshopt login_shell\nexit 4'
expect "without a command, a login shell opens, by the folder's real path" \
    eval 'test "${launcher_status}" = 4 && grep --quiet --line-regexp "${main_checkout}/folder" "${launcher_output}" &&
        grep --quiet "^login_shell.*on$" "${launcher_output}"'
expect "with a terminal, and the box stops after it" \
    eval 'called_any "podman exec .*--tty" && no_box_runs'

# --- Joining, and the last one out ------------------------------------------------

main_box="$(box_name_for main-checkout "${main_checkout}")"
release_file="${scratch_directory}/release"
# Keeps the box up from another launcher, until release_holder.
hold_box() {
    rm --force "${release_file}"
    start_launcher "${main_checkout}" -- bash -c 'until [[ -e $1 ]]; do sleep 0.05; done' holder "${release_file}"
    holder_pid="${background_pid}"
    holder_mark="${background_mark}"
    wait_until runs_in_box "${main_box}" "holder ${release_file}"
}
release_holder() {
    touch "${release_file}"
    background_pid="${holder_pid}"
    # Its own mark for the wait, then back: marks are never used twice.
    local last_mark="${background_mark}"
    background_mark="${holder_mark}"
    wait_for_launcher
    background_mark="${last_mark}"
}

expect "a launcher's command holds the box" hold_box
run_launcher "${main_checkout}" -- bash -c 'exit 5'
expect "a second launcher joins the box, and passes its command's status on" \
    eval 'test "${launcher_status}" = 5 && messages_have "joining ${main_box}" && ! called_any "podman run" && ! called_any activate'
expect "and leaves it up for the first" runs_in_box "${main_box}" "holder ${release_file}"
expect_refusal "unlock refuses while the box runs" "leave its shells first" "${main_checkout}" unlock
expect "and leaves the flag" eval '! called_any sudo'
expect_refusal "remove --yes refuses while the box runs" "leave its shells first" "${projects}" remove --yes "${main_checkout}"
expect "and leaves the checkout" test -e "${main_checkout}/README"
chattr -i "${main_config}"
expect_refusal "a join checks the lock again" "isn't immutable" "${main_checkout}" -- true
chattr +i "${main_config}"
release_holder
expect "the box stops when the last one leaves" eval 'test "${background_status}" = 0 && no_box_runs'

# --- Signals ------------------------------------------------------------------

# Starts a sleep in the box and waits until it runs there. The number tells it
# apart from other sleeps.
start_sleep_in_box() {
    start_launcher "${main_checkout}" -- sleep 298
    wait_until runs_in_box "${main_box}" "sleep 298"
}
# The background launcher's process group, as the pane's terminal or the
# host's bash in it signals it.
signal_group() {
    kill -s "$1" -- "-${background_pid}" 2>/dev/null || true
}

rm --force "${exit_watch_log}"
expect "a command runs in the box, for a closed pane" start_sleep_in_box
# Twice, as the host's bash in the pane sends one of its own. stderr off, as
# bash may report the job's end during the sleep.
{
    signal_group HUP
    sleep 0.01
    signal_group HUP
    wait_for_launcher
} 2>/dev/null
expect "a closed pane stops the box" wait_until no_box_runs
expect "and leaves a line in exit-watch.log" wait_until grep --quiet "watch done" "${exit_watch_log}"

expect "a command runs in the box, for a killed launcher" start_sleep_in_box
kill -s KILL "${background_pid}"
wait_for_launcher
expect "a SIGKILL of the launcher alone stops the box" wait_until no_box_runs

# Beside another launcher's command, the box stays and only the launcher's own
# goes: a closed pane and Ctrl+C both leave it behind in the box.
for signal_name in HUP INT; do
    hold_box
    expect "a command runs beside another, for SIG${signal_name}" start_sleep_in_box
    signal_group "${signal_name}"
    wait_for_launcher
    expect "SIG${signal_name} beside another shell ends the launcher's own command in the box" \
        wait_until eval '! runs_in_box "${main_box}" "sleep 298"'
    expect "and leaves the other and the box" runs_in_box "${main_box}" "holder ${release_file}"
    release_holder
    expect "until that one leaves" wait_until no_box_runs
done

# How it's ended there: a SIGHUP, as from a closed terminal, so an editor or a
# shell can save its state; a SIGKILL when the launcher's shell stays. Not for
# a command that ignores the SIGHUP under a shell that doesn't: that one runs
# on for as long as another shell keeps the box up.
hold_box
hangup_seen="${scratch_directory}/hangup-seen"
start_launcher "${main_checkout}" -- bash -c 'trap "touch \"$1\"; exit" HUP; while true; do sleep 0.05; done' saves-state "${hangup_seen}"
wait_until runs_in_box "${main_box}" "saves-state ${hangup_seen}"
signal_group HUP
wait_for_launcher
expect "a command left behind in the box gets a SIGHUP first" wait_until test -e "${hangup_seen}"
printf 'trap "" HUP\n' >"${box_home}/.bash_profile"
start_sleep_in_box
signal_group HUP
wait_for_launcher
expect "and a SIGKILL when its shell ignores that" wait_until eval '! runs_in_box "${main_box}" "sleep 298"'
: >"${box_home}/.bash_profile"
release_holder

hold_box
start_sleep_in_box
touch "${stand_in_state}/top-fails"
signal_group HUP
wait_for_launcher
expect "a box podman can't list is left running" \
    eval 'wait_until grep --quiet "leaving it running" "${exit_watch_log}" && box_runs "${main_box}"'
rm "${stand_in_state}/top-fails"
release_holder
podman stop "${main_box}" || true

touch "${stand_in_state}/activate-waits"
for signal_name in INT TERM HUP; do
    expected_status=$((128 + $(kill -l "${signal_name}")))
    : >"${calls_log}"
    start_launcher "${main_checkout}" -- touch "${scratch_directory}/ran"
    wait_until called_any "activate with"
    signal_group "${signal_name}"
    wait_for_launcher
    expect "SIG${signal_name} during activate stops the half set-up box, with status ${expected_status}" \
        eval 'test "${background_status}" = "${expected_status}" && no_box_runs && test ! -e "${scratch_directory}/ran"'
    expect "and removes activate's log" test -z "$(ls "${launcher_temp}")"
done
rm "${stand_in_state}/activate-waits"

# --- The scan -------------------------------------------------------------------
# What a box can leave in the checkout for the host's git: warned about at a
# start, and when the last shell leaves.

make_locked_checkout scanned
run_launcher "${checkout}" -- true
expect "a clean checkout gives no warning" eval '! messages_have warning'
run_launcher "${checkout}" -- mkdir --parents nested/.git
expect "what the box plants is warned about when its last shell leaves" \
    eval 'messages_have "repositories further down" && grep --quiet --line-regexp "  ${checkout}/nested/.git" "${launcher_messages}"'

mkdir --parents "${checkout}/bare/objects" "${checkout}/bare/refs" "${checkout}/vendored" "${checkout}/lone-head"
for head_folder in bare lone-head; do
    printf 'ref: refs/heads/main\n' >"${checkout}/${head_folder}/HEAD"
done
printf 'gitdir: ../.git/modules/vendored\n' >"${checkout}/vendored/.git"
for marked_file in hidden-change assumed; do
    printf 'x\n' >"${checkout}/${marked_file}"
    git -C "${checkout}" add "${marked_file}"
done
git -C "${checkout}" update-index --skip-worktree hidden-change
git -C "${checkout}" update-index --assume-unchanged assumed
run_launcher "${checkout}" -- true
for reported_line in "${checkout}/nested/.git" "${checkout}/bare" "${checkout}/vendored/.git" "S hidden-change" "h assumed"; do
    expect "the scan reports ${reported_line#"${projects}/"}, at the start and at the end" \
        test "$(grep --count --fixed-strings --line-regexp "  ${reported_line}" "${launcher_messages}")" = 2
done
expect "the scan leaves a lone HEAD out" eval '! messages_have lone-head'
expect "a warning doesn't stop the box" test "${launcher_status}" = 0

# --- tmux ---------------------------------------------------------------------

export TMUX=socket TMUX_PANE=%7
run_launcher "${main_checkout}" <<<"cat ${stand_in_state}/pane-mark"
expect "a shell marks its pane with the checkout" test "$(cat "${launcher_output}")" = "${main_checkout}"
expect "and unmarks it when it ends" test ! -e "${stand_in_state}/pane-mark"
run_launcher "${main_checkout}" -- true
expect "a command without a terminal leaves the pane unmarked" eval '! called_any "tmux set-option"'

# The shell's input stays open, so it's there when the signal comes. A mark
# left behind would offer a push in a pane without a box.
shell_input="${scratch_directory}/shell-input"
mkfifo "${shell_input}"
exec {shell_input_fd}<>"${shell_input}"
for signal_name in INT TERM HUP; do
    start_launcher "${main_checkout}" <&"${shell_input_fd}"
    wait_until runs_in_box "${main_box}" "--login"
    expect "a shell's pane is marked, for SIG${signal_name}" test -e "${stand_in_state}/pane-mark"
    signal_group "${signal_name}"
    wait_for_launcher
    expect "SIG${signal_name} during a shell unmarks the pane" test ! -e "${stand_in_state}/pane-mark"
    expect "and stops the box" wait_until no_box_runs
done
exec {shell_input_fd}>&-

run_launcher "${projects}" popup client %7
expect "the popup in a pane without a box says so" \
    eval 'test "${launcher_status}" = 0 && called "tmux display-message -c client devjail: no box runs in this pane"'
printf '%s\n' "${main_checkout}" >"${stand_in_state}/pane-mark"
run_launcher "${projects}" popup client %7
expect "the popup in a box's pane runs devjail push there, and waits for Enter" \
    eval 'test "${launcher_status}" = 1 && called_any "tmux display-popup -c client -t %7 " &&
        messages_have "${main_config} has no remote" && messages_have "Enter closes this popup"'
unset TMUX TMUX_PANE

# --- remove ---------------------------------------------------------------------

# With 2, wrong usage, and from launcher.sh with 1.
for wrong_arguments in "" "--yes" "--yes one two" "--y ${main_checkout}"; do
    # shellcheck disable=SC2086 # one argument a word
    run_launcher "${main_checkout}" remove ${wrong_arguments}
    expect "remove removes nothing without exactly one checkout named: remove ${wrong_arguments/${projects}/…}" \
        eval 'test "${launcher_status}" != 0 && ! called_any "\\(podman\\|sudo\\) " && test -e "${main_checkout}/README"'
done
expect_refusal "nor with an empty name, as from an unset variable" "needs the checkout's folder" "${main_checkout}" remove --yes ""
git init --quiet "${test_home}"
expect_refusal "remove refuses the home directory" "won't remove" "${projects}" remove --yes "${test_home}"

make_locked_checkout removed
box_name="$(box_name_for removed "${checkout}")"
run_launcher "${checkout}" -- touch not-committed
run_launcher "${projects}" remove "${checkout}"
expect "remove without a terminal to answer from removes nothing" \
    eval 'test "${launcher_status}" = 1 && messages_have "nothing removed" && test -e "${checkout}/README" && ! called_any sudo'
expect "after showing what would be lost" \
    eval 'messages_have "?? not-committed" && messages_have "First commit" && messages_have "${box_name}-home"'
run_in_terminal "${projects}" '"${launcher_file}" remove "${checkout}"' <<<n
expect "on n, remove removes nothing" eval 'test "${launcher_status}" = 1 && test -e "${checkout}/README"'
run_in_terminal "${projects}" '"${launcher_file}" remove "${checkout}"' <<<y
expect "on y, remove takes the flag off, then the volume and the checkout" \
    eval 'test "${launcher_status}" = 0 && called "sudo chattr -i ${checkout}/.git/config" &&
        test ! -e "${checkout}" && test ! -e "${stand_in_state}/volumes/${box_name}-home"'
expect "and its line from the list, no other" \
    eval '! grep --quiet --line-regexp "${checkout}" "${checkouts_file}" && grep --quiet --line-regexp "${main_checkout}" "${checkouts_file}"'

# As left by an rm --recursive that the immutable config stopped.
checkout="${projects}/half-removed"
mkdir --parents "${checkout}/.git"
printf '[core]\n' >"${checkout}/.git/config"
chattr +i "${checkout}/.git/config"
run_launcher "${projects}" remove --yes "${checkout}"
expect "remove --yes works without asking, on a half removed checkout too" \
    eval 'test "${launcher_status}" = 0 && test ! -e "${checkout}"'

test_finished=true
printf '\n%d passed, %d failed\n' "${pass_count}" "${fail_count}"
((fail_count == 0))
