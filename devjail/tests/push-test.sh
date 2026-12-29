#!/usr/bin/env bash
#
# Tests devjail push without tmux, podman or a network: a bare repository as
# the remote, a clone of it as the checkout, and what a box can leave in the
# checkout's .git to fake what's shown, or to make the host's git run or write
# something.
#
# - It pushes a new branch and a fast-forward, the commits shown being those
#   the remote gets, also when refs/remotes says otherwise, on "p" (or "P");
#   it pushes nothing on "n", on the old "y", or when up to date.
# - A branch rewritten by an amend or a rebase, or one someone else pushed to:
#   "p" says it needs a force push on "P" and pushes nothing; the summary
#   lists what the remote's branch loses, "r" pairs old and new commits, and
#   "P" pushes it. The lease refuses when the remote moves after the summary.
#   The remote's default branch gets a warning, and is forced on "P" too.
# - Hooks don't run (a pre-push and a reference-transaction hook as canaries),
#   nor a planted submodule's config, whose move it warns about.
# - What's shown is the real commit: replace refs, .mailmap and escape codes in
#   a message change nothing.
# - It refuses a detached HEAD, a symlink in .git, alternates (showing their
#   entries; a file without entries passes), a shallow file, Git LFS, and a
#   remote that's only in the legacy .git/remotes.
# - It uses the checkout's own objects, whatever GIT_OBJECT_DIRECTORY says.
# - --wait waits for Enter, after a refusal too, and keeps the exit status.
#
# Usage:
#   push-test.sh [launcher]
#
#   The launcher is an executable file; by default launcher/devjail.py in
#   the folder above this one. Needs Python, bash, git, less, coreutils,
#   findutils, grep and sed. Runs as devjail's flake check devjail-push too
#   (tests/checks.nix).
#
# Environment:
#   TMPDIR - where its scratch repositories go, removed at the exit.
#
# Outputs:
#   One line per check (PASS or FAIL) and a summary.
#
# Returns:
#   0 when every check passed, 1 when any failed, 2 on wrong usage.

# The canary's commands and the conditions given to eval are in single quotes
# on purpose: they expand there, not here.
# shellcheck disable=SC2016
set -o errexit -o nounset -o pipefail

if (($# > 1)); then
    sed --quiet '/^# Usage:/,/^# Environment:/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//' >&2
    exit 2
fi
launcher_file="$(realpath "${1:-$(dirname "${BASH_SOURCE[0]}")/../launcher/devjail.py}")"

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
# Its own HOME, XDG folders and global git config, so neither the user's git
# config nor the host's state takes part.

scratch_directory="$(mktemp --directory --tmpdir devjail-push-test.XXXXXX)"
trap 'rm --recursive --force "${scratch_directory}"' EXIT
export HOME="${scratch_directory}/home"
export XDG_STATE_HOME="${scratch_directory}/state"
export GIT_CONFIG_GLOBAL="${scratch_directory}/gitconfig"
export GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_WORK_TREE GIT_CONFIG_COUNT DEVJAIL_GIT_PIN DEVJAIL_GIT_CONFIG_BASE
mkdir --parents "${HOME}"
printf '[user]\n\tname = test\n\temail = test@example.invalid\n[init]\n\tdefaultBranch = main\n' >"${GIT_CONFIG_GLOBAL}"

# The canary appends to its log whenever something runs it.
canary_log="${scratch_directory}/canary.log"
canary_script="${scratch_directory}/canary.sh"
printf '#!/bin/sh\necho "fired: $0 $*" >>"%s"\n' "${canary_log}" >"${canary_script}"
chmod +x "${canary_script}"

remote_repository="${scratch_directory}/remote.git"
git init --quiet --bare "${remote_repository}"
checkout="${scratch_directory}/checkout"
git clone --quiet "${remote_repository}" "${checkout}" 2>/dev/null
git -C "${checkout}" commit --quiet --allow-empty --message base
git -C "${checkout}" push --quiet origin main 2>/dev/null

# Hooks a box could leave: read-only in a box, but a generic one runs the
# project's files. Both would fire on a push or a fetch.
for hook_name in pre-push reference-transaction; do
    cp "${canary_script}" "${checkout}/.git/hooks/${hook_name}"
done
: >"${canary_log}"
git -C "${checkout}" update-ref refs/canary-proof HEAD
expect "without push's settings, git runs the planted reference-transaction hook" test -s "${canary_log}"
git -C "${checkout}" update-ref -d refs/canary-proof

push_output="${scratch_directory}/push-output"
# Runs devjail push on the checkout with the answers given, one a line.
# Leaves its output in push_output and its exit status in push_status.
run_push() {
    local push_answers="$1"
    shift
    : >"${canary_log}"
    push_status=0
    printf '%s\n' "${push_answers}" | "${launcher_file}" push "$@" >"${push_output}" 2>&1 || push_status=$?
}
output_has() {
    grep --quiet --fixed-strings -- "$1" "${push_output}"
}
output_lacks() {
    ! output_has "$1"
}
remote_commit() {
    git -C "${remote_repository}" rev-parse --verify --quiet "refs/heads/$1" || true
}
local_head() {
    git -C "${checkout}" rev-parse HEAD
}
commit_in_checkout() {
    git -C "${checkout}" -c core.hooksPath=/dev/null commit --quiet --allow-empty --message "$1"
}

# --- Pushing ------------------------------------------------------------------

git -C "${checkout}" -c core.hooksPath=/dev/null switch --quiet --create feature
commit_in_checkout "first feature commit"
commit_in_checkout "second feature commit"
# The box points refs/remotes at its own HEAD, to look as if nothing is new.
git -C "${checkout}" update-ref refs/remotes/origin/feature HEAD
run_push p "${checkout}"
expect "a new branch is pushed" test "${push_status}" = 0 -a "$(remote_commit feature)" = "$(local_head)"
expect "the summary says it's a new branch" output_has "(new branch)"
expect "the summary lists the new commits, whatever refs/remotes said" \
    eval 'output_has "first feature commit" && output_has "second feature commit"'
expect "the summary leaves out what the remote has" output_lacks " base"
expect "no hook ran during fetch and push" test ! -s "${canary_log}"

run_push p "${checkout}"
expect "up to date, it says so and pushes nothing" \
    eval 'test "${push_status}" = 0 && output_has "nothing to push"'

commit_in_checkout "third feature commit"
run_push n "${checkout}"
expect "on n, nothing is pushed" \
    eval 'test "${push_status}" = 0 && output_has "nothing pushed" && test "$(remote_commit feature)" != "$(local_head)"'
# y pushed before p took its place; now it's one of "anything else".
run_push y "${checkout}"
expect "on y, nothing is pushed" \
    eval 'test "${push_status}" = 0 && output_has "nothing pushed" && test "$(remote_commit feature)" != "$(local_head)"'

run_push p "${checkout}"
expect "a fast-forward is pushed" test "${push_status}" = 0 -a "$(remote_commit feature)" = "$(local_head)"
expect "its summary lists only the commit the remote lacks" \
    eval 'output_has "third feature commit" && output_lacks "second feature commit"'
expect "and says where the remote's branch was" output_has "(at "

commit_in_checkout "fourth feature commit"
run_push P "${checkout}"
expect "P on a fast-forward pushes it as p does" \
    eval 'test "${push_status}" = 0 && test "$(remote_commit feature)" = "$(local_head)" && output_lacks "force-pushed"'

# --- Rewritten history -----------------------------------------------------------

# An amend of a pushed commit, as lazygit's amend and git commit --amend do.
git -C "${checkout}" -c core.hooksPath=/dev/null commit --quiet --amend --allow-empty --message "amended fourth commit"
run_push p "${checkout}"
expect "p on an amended commit says it needs a force push on P, and pushes nothing" \
    eval 'test "${push_status}" = 0 && output_has "which is P" && output_has "nothing pushed" && test "$(remote_commit feature)" != "$(local_head)"'
expect "the summary says the branch was rewritten" output_has "rewritten: needs a force push"
expect "and lists what the remote's branch loses" \
    eval 'output_has "loses 1 commit(s)" && output_has "fourth feature commit"'
expect "the question offers P, not p" eval 'output_has "[P] force push" && output_lacks "[p]ush"'

run_push "$(printf 'r\nn')" "${checkout}"
# Not anchored at the line's start: with answers from a pipe, the view follows
# the question on its line. Empty commits with other messages don't pair up,
# so range-diff lists them as removed (<) and added (>).
expect "r shows the range-diff of the remote's commit and its amended version" \
    eval 'grep --quiet "1: .* < -: .* fourth feature commit" "${push_output}" && grep --quiet -- "-: .* > 1: .* amended fourth commit" "${push_output}"'

run_push P "${checkout}"
expect "P force-pushes the amended commit" \
    eval 'test "${push_status}" = 0 && test "$(remote_commit feature)" = "$(local_head)" && output_has "force-pushed 1 commit(s)"'
expect "no hook ran during the force push" test ! -s "${canary_log}"
expect "a branch other than the default one gets no default-branch warning" output_lacks "default branch"

# A rebase onto a main that moved on, pushed by someone else.
moving_clone="${scratch_directory}/moving-clone"
git clone --quiet "${remote_repository}" "${moving_clone}" 2>/dev/null
git -C "${moving_clone}" commit --quiet --allow-empty --message "main moves on"
git -C "${moving_clone}" push --quiet origin main 2>/dev/null
git -C "${checkout}" -c core.hooksPath=/dev/null fetch --quiet origin
git -C "${checkout}" -c core.hooksPath=/dev/null rebase --quiet origin/main
run_push P "${checkout}"
expect "a branch rebased onto a newer main is force-pushed on P" \
    eval 'test "${push_status}" = 0 && test "$(remote_commit feature)" = "$(local_head)" && output_has "loses 4 commit(s)"'
expect "its summary leaves out main's new commit, which the remote has" output_lacks "main moves on"

# The remote's branch moves after the summary, before P: the lease on what was
# shown refuses. The answer waits until the question is out, so the move lands
# between the launcher's ls-remote and its push.
git -C "${checkout}" -c core.hooksPath=/dev/null commit --quiet --amend --allow-empty --message "amended once more"
git -C "${moving_clone}" fetch --quiet origin
git -C "${moving_clone}" switch --quiet --create feature origin/feature
git -C "${moving_clone}" commit --quiet --allow-empty --message "pushed during the question"
: >"${canary_log}"
push_status=0
# Reading push_output while the launcher writes it is the point: the answer
# waits for the question to show up there.
# shellcheck disable=SC2094
{
    for _ in {1..100}; do
        grep --quiet --fixed-strings "Force-push" "${push_output}" 2>/dev/null && break
        sleep 0.1
    done
    git -C "${moving_clone}" push --quiet origin feature 2>/dev/null
    printf 'P\n'
} | "${launcher_file}" push "${checkout}" >"${push_output}" 2>&1 || push_status=$?
expect "the lease refuses when the remote's branch moved after the summary" \
    eval 'test "${push_status}" = 1 && output_has "pushing to origin failed" && test "$(remote_commit feature)" = "$(git -C "${moving_clone}" rev-parse HEAD)"'
git -C "${checkout}" -c core.hooksPath=/dev/null fetch --quiet origin
git -C "${checkout}" -c core.hooksPath=/dev/null reset --quiet --hard "$(remote_commit feature)"

# The remote's default branch, main (its HEAD), amended, as in a project
# where main is the only branch: a warning, then the same keys as any other
# branch.
git -C "${checkout}" -c core.hooksPath=/dev/null switch --quiet main
git -C "${checkout}" -c core.hooksPath=/dev/null reset --quiet --hard origin/main
git -C "${checkout}" -c core.hooksPath=/dev/null commit --quiet --amend --allow-empty --message "amended main"
run_push p "${checkout}"
expect "p on an amended default branch warns, names P, and pushes nothing" \
    eval 'test "${push_status}" = 0 && output_has "default branch: whoever pulled it" && output_has "which is P" && test "$(remote_commit main)" = "$(git -C "${moving_clone}" rev-parse main)"'
run_push P "${checkout}"
expect "P force-pushes the amended default branch" \
    eval 'test "${push_status}" = 0 && test "$(remote_commit main)" = "$(local_head)" && output_has "force-pushed 1 commit(s)"'
git -C "${checkout}" -c core.hooksPath=/dev/null switch --quiet feature

# --- What's shown is the real commit --------------------------------------------

commit_in_checkout "real subject"
real_commit="$(local_head)"
decoy_commit="$(git -C "${checkout}" commit-tree -p "${real_commit}^" -m "decoy subject" "${real_commit}^{tree}")"
git -C "${checkout}" replace "${real_commit}" "${decoy_commit}"
expect "plain git log shows the replace ref's decoy" \
    test "$(git -C "${checkout}" log -1 --format=%s)" = "decoy subject"
printf 'Trusted Person <trusted@example.invalid> <test@example.invalid>\n' >"${checkout}/.mailmap"
git -C "${checkout}" -c core.hooksPath=/dev/null commit --quiet --allow-empty --message "$(printf 'hides \033[2K\033[1Athe line above')"
run_push n "${checkout}"
expect "push shows the real commit, not the replace ref's" \
    eval 'output_has "real subject" && output_lacks "decoy subject"'
expect "push shows the real author, not the .mailmap's" \
    eval 'output_has "test <test@example.invalid>" && output_lacks "Trusted Person"'
expect "no escape code from a message reaches the terminal" \
    test "$(grep --count "$(printf '\033')" "${push_output}" || true)" = 0
git -C "${checkout}" replace --delete "${real_commit}" >/dev/null
rm --force "${checkout}/.mailmap"

# A planted submodule: its config names the canary as core.fsmonitor, and a
# commit moves its gitlink.
planted_submodule="${checkout}/sub"
git init --quiet "${planted_submodule}"
git -C "${planted_submodule}" commit --quiet --allow-empty --message sub
git -C "${planted_submodule}" config core.fsmonitor "${canary_script}"
git -C "${checkout}" update-index --add --cacheinfo "160000,$(git -C "${planted_submodule}" rev-parse HEAD),sub"
git -C "${checkout}" -c core.hooksPath=/dev/null -c core.fsmonitor=false commit --quiet --message "adds a submodule"
run_push n "${checkout}"
expect "push warns about the moved submodule" \
    eval 'output_has "move submodules" && grep --quiet "^ *sub$" "${push_output}"'
expect "and runs nothing of the submodule's config" test ! -s "${canary_log}"
rm --recursive --force "${planted_submodule}"
git -C "${checkout}" -c core.hooksPath=/dev/null reset --quiet --hard "$(remote_commit feature)"

# --- Refusals -----------------------------------------------------------------

other_clone="${scratch_directory}/other-clone"
git clone --quiet --branch feature "${remote_repository}" "${other_clone}" 2>/dev/null
git -C "${other_clone}" commit --quiet --allow-empty --message "someone else's commit"
git -C "${other_clone}" push --quiet origin feature 2>/dev/null
commit_in_checkout "diverged commit"
run_push p "${checkout}"
expect "p on a branch someone else pushed to says it needs a force push, and pushes nothing" \
    eval 'test "${push_status}" = 0 && output_has "which is P" && test "$(remote_commit feature)" = "$(git -C "${other_clone}" rev-parse HEAD)"'
expect "and lists their commit as one the remote's branch would lose" \
    eval 'output_has "loses 1 commit(s)" && output_has "someone else"'
git -C "${checkout}" -c core.hooksPath=/dev/null reset --quiet --hard origin/feature

git -C "${checkout}" -c core.hooksPath=/dev/null switch --quiet --detach
run_push p "${checkout}"
expect "a detached HEAD is refused" eval 'test "${push_status}" = 1 && output_has "detached"'
git -C "${checkout}" -c core.hooksPath=/dev/null switch --quiet feature

commit_in_checkout "unpushed commit"
mkdir --parents "${scratch_directory}/elsewhere"
ln --symbolic "${scratch_directory}/elsewhere" "${checkout}/.git/refs/remotes/planted"
run_push p "${checkout}"
expect "a symlink in .git is refused" eval 'test "${push_status}" = 1 && output_has "is a symlink"'
rm --force "${checkout}/.git/refs/remotes/planted"

# An alternates file with an entry is refused and its entry shown; the
# comment line beside it isn't shown, as git skips it.
printf '# a comment\n%s\n' "${scratch_directory}/elsewhere" >"${checkout}/.git/objects/info/alternates"
run_push p "${checkout}"
expect "alternates are refused, their entry shown" \
    eval 'test "${push_status}" = 1 && output_has "outside the checkout" && grep --quiet "^ *${scratch_directory}/elsewhere$" "${push_output}" && output_lacks "a comment"'
# One without entries, as Claude Code's sandbox leaves behind, gets through to
# the question ("n", so nothing is pushed yet).
printf '\n# only a comment\n' >"${checkout}/.git/objects/info/alternates"
run_push n "${checkout}"
expect "an alternates file without entries passes" \
    eval 'test "${push_status}" = 0 && output_has "nothing pushed"'
rm --force "${checkout}/.git/objects/info/alternates"

git -C "${checkout}" rev-parse HEAD >"${checkout}/.git/shallow"
run_push p "${checkout}"
expect "a shallow file is refused" eval 'test "${push_status}" = 1 && output_has "shallow"'
rm --force "${checkout}/.git/shallow"

printf '*.bin filter=lfs diff=lfs merge=lfs -text\n' >"${checkout}/.gitattributes"
git -C "${checkout}" add .gitattributes
git -C "${checkout}" -c core.hooksPath=/dev/null commit --quiet --message "uses LFS"
run_push p "${checkout}"
expect "a branch with Git LFS is refused" eval 'test "${push_status}" = 1 && output_has "Git LFS"'
git -C "${checkout}" -c core.hooksPath=/dev/null reset --quiet --hard HEAD^

expect "nothing reached the remote through the refusals" \
    test "$(remote_commit feature)" = "$(git -C "${other_clone}" rev-parse HEAD)"

# A remote only in the legacy .git/remotes, which the box can write: git
# would push there, and to a remote of the box's choosing.
legacy_checkout="${scratch_directory}/legacy-checkout"
box_remote="${scratch_directory}/box-remote.git"
git init --quiet --bare "${box_remote}"
git clone --quiet "${remote_repository}" "${legacy_checkout}" 2>/dev/null
git -C "${legacy_checkout}" remote remove origin
mkdir --parents "${legacy_checkout}/.git/remotes"
printf 'URL: %s\nPush: refs/heads/*:refs/heads/*\n' "${box_remote}" >"${legacy_checkout}/.git/remotes/origin"
run_push p "${legacy_checkout}"
expect "a remote only in .git/remotes is refused" \
    eval 'test "${push_status}" = 1 && output_has "has no remote" && test -z "$(git -C "${box_remote}" for-each-ref)"'
run_push p --remote origin "${legacy_checkout}"
expect "also when it's named with --remote" \
    eval 'test "${push_status}" = 1 && output_has "no remote origin" && test -z "$(git -C "${box_remote}" for-each-ref)"'

# --- The caller's environment -------------------------------------------------

# Variables that point git at other objects: with them git finds no commit.
mkdir --parents "${scratch_directory}/other-objects"
export GIT_OBJECT_DIRECTORY="${scratch_directory}/other-objects"
expect "without push's care, git takes its objects from GIT_OBJECT_DIRECTORY" \
    eval '! git -C "${checkout}" rev-parse --verify --quiet "HEAD^{commit}" >/dev/null 2>&1'
run_push n "${checkout}"
unset GIT_OBJECT_DIRECTORY
expect "push uses the checkout's own objects all the same" \
    eval 'test "${push_status}" = 0 && output_has "nothing pushed"'

# --- --wait, as from the popup ------------------------------------------------

run_push "$(printf 'n\n')" --wait "${checkout}"
expect "--wait asks for Enter before it ends" \
    eval 'test "${push_status}" = 0 && output_has "Enter closes"'
git -C "${checkout}" -c core.hooksPath=/dev/null switch --quiet --detach
run_push "" --wait "${checkout}"
expect "--wait asks after a refusal too, and keeps its status" \
    eval 'test "${push_status}" = 1 && output_has "detached" && output_has "Enter closes"'
git -C "${checkout}" -c core.hooksPath=/dev/null switch --quiet feature

push_status=0
"${launcher_file}" popup >"${push_output}" 2>&1 || push_status=$?
# argparse's message and status 2; launcher.sh has its own and 1.
expect "popup without a client and a pane is refused" \
    eval 'test "${push_status}" != 0 && { output_has "takes a client and a pane" || output_has "required: client, pane"; }'

printf '\n%d passed, %d failed\n' "${pass_count}" "${fail_count}"
((fail_count == 0))
