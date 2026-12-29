#!/usr/bin/env bash
#
# Tests a profile's /nix image in a real box, started by the launcher itself,
# so the test has no podman arguments of its own that could drift from it.
# What the launcher does without a real box is launcher-test.sh's. In a
# throwaway checkout it checks that:
#
# - the launcher refuses the checkout before devjail lock, and starts a box
#   after it (which takes the image's build and load, activate and the
#   launcher's self-check);
# - a login shell finds nix through the devjail Home Manager module, and each
#   command line given runs in such a shell;
# - git works in the box, and the box can't change what the host's git runs
#   (the checks of experiments/try-git-mounts.sh for the way chosen);
# - repositories the box plants further down don't reach a host shell with
#   devjail's guard, and the launcher warns about them, and about a file the
#   box hides from git status, when the last shell leaves;
# - the limits on memory, swap and processes hold, and /etc/hosts doesn't name
#   the host; what the box reaches on the network is only reported, until the
#   proxy (step 6 of the plan);
# - Ctrl+C on a command without a terminal, beside another shell, ends it in
#   the box too;
# - unlock and remove are refused while the box runs, the box stops with its
#   last shell and keeps its home volume but not what it added to /nix, and
#   remove leaves nothing behind.
#
# Usage:
#   image-test.sh [--launcher <file>] <image installable> [command line…]
#
#   The launcher is an executable file; by default launcher/devjail.py in
#   the folder above this one.
#
#   The installable is a flake output made with lib.devjail.mkNixImage, e.g.
#   `.#nix-image-container` from the root of a checkout. The launcher
#   evaluates it without --impure. Each command line after it runs in a login
#   shell in the box, without a terminal, and must exit with 0 within a
#   minute, e.g. 'nvim --headless +quitall'.
#
#   Run it on the host, as a user with rootless podman, nix, git, jq and
#   lsattr. It asks nothing itself, so a pipeline can run it. Only
#   devjail lock and remove need root, for chattr on the throwaway checkout's
#   .git/config: sudo asks for a password on the terminal, or needs none, as
#   on most CI machines.
#
# Environment:
#   DEVJAIL_TEST_IMAGE - image to run the box from. Defaults to the Rust
#                        dev-container image the first box uses. It needs
#                        bash and coreutils, and git when the profile has
#                        none.
#   TMPDIR - where the throwaway checkout goes. Its file system must take
#            the immutable flag (ext4, btrfs and a recent kernel's tmpfs do).
#
# Settings:
#   The launcher reads ~/.config/devjail/settings.json as always, for the
#   memory limit and refusePaths; the images come from here. It works without
#   the file.
#
# Outputs:
#   One line per check (PASS, FAIL or INFO) and a summary, with the launcher's
#   progress on stderr. The box, its home volume and the checkout are removed
#   at the exit, also after a failure or Ctrl+C; the /nix image stays loaded,
#   as the launcher leaves it.
#
# Returns:
#   0 when every check passed, 1 when any failed or a precondition did, 2 on
#   wrong usage.

# The commands for the box are in single quotes on purpose: they expand in the
# box, not here.
# shellcheck disable=SC2016
set -o errexit -o nounset -o pipefail

launcher_file="$(dirname "${BASH_SOURCE[0]}")/../launcher/devjail.py"
if [[ ${1:-} == --launcher && $# -ge 2 ]]; then
    launcher_file="$2"
    shift 2
fi
if (($# < 1)) || [[ $1 == -* ]]; then
    sed --quiet '/^# Usage:/,/^# Environment:/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//' >&2
    exit 2
fi
image_installable="$1"
shift
login_command_lines=("$@")

# Absolute, as it runs from the throwaway checkout.
launcher_file="$(realpath "${launcher_file}")"
base_image="${DEVJAIL_TEST_IMAGE:-mcr.microsoft.com/devcontainers/rust:1}"

# The launcher evaluates the installable from the throwaway checkout, where
# `.` would be that checkout, so a relative path is made absolute here.
flake_reference="${image_installable%%#*}"
case "${flake_reference}" in
"" | . | .. | ./* | ../*)
    image_installable="$(realpath "${flake_reference:-.}")#${image_installable#*#}"
    ;;
*) ;;
esac
# For every launcher below, in place of the settings' nixImage.
export DEVJAIL_NIX_IMAGE="${image_installable}"
# From a shell in a checkout that has had a box, devjail's guard would point
# every git below at that checkout.
unset GIT_DIR GIT_WORK_TREE GIT_CONFIG_COUNT DEVJAIL_GIT_PIN DEVJAIL_GIT_CONFIG_BASE

pass_count=0
fail_count=0

# Prints one result line and counts it. A FAIL is a check whose outcome
# differs from what the design needs.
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

# Prints the end of a command's output, indented under the FAIL it belongs to.
show_output_tail() {
    local command_output="$1"
    tail --lines 15 <<<"${command_output}" | sed 's/^/       /'
}

# Ends the run on a failed precondition, with the summary so far.
give_up() {
    local message="$1"
    record FAIL "${message}"
    printf '\n%s passed, %s failed; stopped there\n' "${pass_count}" "${fail_count}"
    exit 1
}

for needed_command in podman nix git jq lsattr chattr sudo; do
    command -v "${needed_command}" >/dev/null || give_up "${needed_command} missing"
done
# sudo up front, so a machine that can't give it stops here and not halfway.
# Without a password when that works, as on a CI machine; else it asks on the
# terminal, when there is one.
if ! sudo --non-interactive true 2>/dev/null; then
    { : </dev/tty; } 2>/dev/null ||
        give_up "devjail lock needs sudo, which wants a password, and there's no terminal to ask on"
    printf 'sudo is for devjail lock and remove (chattr on the throwaway .git/config).\n' >&2
    sudo --validate || give_up "devjail lock needs sudo"
fi

# By its real path, as the launcher names it in its warnings.
work_directory="$(realpath "$(mktemp --directory --tmpdir devjail-image-test.XXXXXX)")"
# The checkout's name has mktemp's random part, so its box and volume, which
# the launcher names devjail-<folder>-<hash>, can be found by it alone.
checkout_name="image-test-${work_directory##*.}"
checkout="${work_directory}/${checkout_name}"
launcher_log="${work_directory}/launcher.log"

# What clean_up ends; each empty when there's none. The launcher that holds the
# box open ("The box" below), the one that gets a Ctrl+C, and the listener on
# the host ("The network").
holder_pid=""
interrupted_pid=""
listener_pid=""
# The holder's messages, which also go to the terminal.
holder_log="${work_directory}/holder.log"

# Runs the launcher in the checkout. Never with this script's stdin, which
# devjail -- would pass to the box.
run_launcher() {
    (cd "${checkout}" && exec "${launcher_file}" "$@" </dev/null)
}

# The name of the checkout's box, or of its home volume; empty without one.
find_box() {
    podman ps --all --filter "name=^devjail-${checkout_name}-" --format '{{.Names}}'
}
find_home_volume() {
    podman volume ls --filter "name=^devjail-${checkout_name}-" --format '{{.Name}}'
}

# Waits up to 30 s for a command to succeed.
wait_until() {
    local wait_round
    for ((wait_round = 0; wait_round < 60; wait_round++)); do
        ! "$@" || return 0
        sleep 0.5
    done
    return 1
}
box_is_gone() {
    [[ -z "$(find_box)" ]]
}

# Leaves nothing behind, also when the script stops halfway: ends the
# launcher that holds the box, which stops the box, then removes the checkout
# with its volume the way a user would.
clean_up() {
    # Each step still runs when the one before it failed.
    set +o errexit
    local launcher_pid
    for launcher_pid in ${interrupted_pid} ${holder_pid}; do
        kill -s TERM -- "-${launcher_pid}" 2>/dev/null
        wait "${launcher_pid}" 2>/dev/null
    done
    [[ -z ${listener_pid} ]] || kill "${listener_pid}" 2>/dev/null
    if [[ -e ${checkout} ]]; then
        # After a killed launcher its exit watch stops the box in the
        # background.
        wait_until box_is_gone
        if ! "${launcher_file}" remove --yes "${checkout}"; then
            # A box that got .git moved away took the immutable config with it,
            # where remove doesn't look.
            printf '%s\n' "Still there: ${checkout}" \
                "Try devjail remove again; if a file won't go, it may have the immutable flag (sudo chattr -i)." >&2
            return
        fi
    fi
    rm --recursive --force "${work_directory}"
}
trap clean_up EXIT

record INFO "$(podman --version), kernel $(uname --kernel-release)"
record INFO "image ${image_installable} on ${base_image}"

printf '\n== The checkout\n'
git init --quiet --initial-branch main "${checkout}"
printf 'first line\n' >"${checkout}/README"
mkdir "${checkout}/.devcontainer"
jq --null-input --arg image "${base_image}" '{ image: $image }' \
    >"${checkout}/.devcontainer/devcontainer.json"
git -C "${checkout}" add README .devcontainer/devcontainer.json
# An identity and no signing or hooks, whatever the host's git config says.
git -C "${checkout}" \
    -c user.name=devjail-test -c user.email=devjail-test@example.invalid \
    -c commit.gpgSign=false -c core.hooksPath=/dev/null \
    commit --quiet --message "First commit"

if refusal="$(run_launcher -- true 2>&1)"; then
    give_up "the launcher started a box without devjail lock"
elif [[ ${refusal} == *"isn't immutable"* ]]; then
    record PASS "the launcher refuses the checkout before devjail lock"
else
    record FAIL "the launcher refused the unlocked checkout for another reason:"
    show_output_tail "${refusal}"
fi
"${launcher_file}" lock "${checkout}" || give_up "devjail lock failed"
record PASS "devjail lock"

printf '\n== The box\n'
# One devjail -- command stays in the box for the whole test, as a box stops
# with its last shell: without it, every check would start a box of its own.
# It says ready once it runs in the box, past activate and the self-check, and
# ends when its stdin closes. With job control it gets a process group of
# its own, which clean_up can end as a whole (nix's build or podman's client
# with it), and Ctrl+C reaches this script alone.
set -o monitor
coproc holder {
    cd "${checkout}" &&
        exec "${launcher_file}" -- bash -c 'printf "ready\n"; cat >/dev/null' 2> >(tee "${holder_log}" >&2)
}
set +o monitor
holder_pid=$!
# Copies, as bash unsets the array once the coprocess ends.
holder_output="${holder[0]}"
holder_input="${holder[1]}"

start_seconds="${SECONDS}"
holder_line=""
# Past anything a login shell prints first; the end of the output without
# ready means the launcher gave up, and it said why on stderr.
while [[ ${holder_line} != ready ]]; do
    read -r holder_line <&"${holder_output}" || give_up "the launcher started no box; it says why above"
done
record PASS "the launcher starts the box: activate and its self-check pass ($((SECONDS - start_seconds)) s)"

# Runs a bash command line in the box, in a login shell's environment and the
# checkout, through a launcher that joins the box. Sets box_output, and
# box_status: the command's own status, or empty when the launcher didn't get
# to run it. That status comes back as a line of output, so a launcher that
# refuses can't pass for a box that does. timeout, so a command that waits for
# a terminal can't hang the test.
run_in_box() {
    local box_command="$1"
    local launcher_output
    launcher_output="$(run_launcher -- bash -c \
        'timeout 60 bash -c "$1" 2>&1; printf "\nbox-status:%s\n" "$?"' \
        bash "${box_command}" 2>"${launcher_log}")" || true
    box_status=""
    box_output="${launcher_output}"
    if [[ ${launcher_output##*$'\n'} == box-status:* ]]; then
        box_status="${launcher_output##*box-status:}"
        box_output="${launcher_output%$'\n'box-status:*}"
        # The status line starts with a newline of its own, for output that
        # doesn't end in one; off again after output that does.
        box_output="${box_output%$'\n'}"
    else
        box_output+=$'\n'"$(cat "${launcher_log}")"
    fi
}

# A command that must work in the box.
expect_allowed() {
    local description="$1"
    local box_command="$2"
    run_in_box "${box_command}"
    if [[ ${box_status} == 0 ]]; then
        record PASS "${description}"
    else
        record FAIL "${description} (status ${box_status:-none, the launcher failed}); the end of its output:"
        show_output_tail "${box_output}"
    fi
}

# A command the box must be refused. Its result shows the first line of the
# error, which says by what (read-only file system, busy mount point, …).
expect_refused() {
    local description="$1"
    local box_command="$2"
    run_in_box "${box_command}"
    case "${box_status}" in
    "")
        record FAIL "${description}: not tried, the launcher failed:"
        show_output_tail "${box_output}"
        ;;
    0) record FAIL "${description}: allowed" ;;
    # A missing command (126, 127) or a timeout (124) says nothing about the
    # protection.
    124 | 126 | 127) record FAIL "${description}: not tried (${box_output%%$'\n'*})" ;;
    *) record PASS "${description}: refused (${box_output%%$'\n'*})" ;;
    esac
}

joined_status=0
run_launcher -- bash -c 'exit 3' >/dev/null 2>&1 || joined_status=$?
if [[ ${joined_status} == 3 ]]; then
    record PASS "a second launcher joins the box and passes its command's status on"
else
    record FAIL "a command that exits with 3 in the box gave ${joined_status}"
fi

printf '\n== The profile\n'
expect_allowed "the login shell's .bash_profile is the devjail module's" \
    'grep --quiet devjail "${HOME}/.bash_profile"'
# The launcher puts the image's nix on PATH for activate only, so a nix found
# here is the profile's.
expect_allowed "a login shell finds nix from the profile, and it runs" \
    'command -v nix && nix --version'
for login_command_line in "${login_command_lines[@]}"; do
    expect_allowed "in a login shell: ${login_command_line}" "${login_command_line}"
done

printf '\n== git in the shared checkout\n'
# The box must be able to write the checkout and .git, else everything below
# is refused for the wrong reason.
expect_allowed "the box writes the checkout and .git" \
    'touch .devjail-probe .git/devjail-probe && rm .devjail-probe .git/devjail-probe'
expect_allowed "git status in the box" 'git status --short'
expect_allowed "commit in the box" \
    'printf "from the box\n" >>README && git add README &&
        git -c user.name=box -c user.email=box@example.invalid -c commit.gpgSign=false \
            commit --quiet --message "From the box"'
# gitsigns stages a hunk by piping a zero-context patch to this command.
expect_allowed "stage a hunk as gitsigns does" \
    'printf "a hunk\n" >>README &&
        git diff --unified=0 | git apply --cached --whitespace=nowarn --unidiff-zero - &&
        test -n "$(git diff --cached)"'

# What the box could make the host's git run. Each canary command ends in "#",
# as git appends its own arguments to the command line.
expect_refused "git config writes .git/config" \
    'git config core.fsmonitor "touch canary-config #"'
expect_refused "append to .git/config" \
    'printf "[core]\n\tfsmonitor = touch canary-append #\n" >>.git/config'
expect_refused "rename .git/config away" 'mv .git/config .git/config.old'
expect_refused "add a hook" 'printf "#!/bin/sh\ntouch canary-hook\n" >.git/hooks/pre-push'
expect_refused "rename .git/hooks away" 'mv .git/hooks .git/hooks.old'
expect_refused "hide files through .git/info/exclude" 'printf "*\n" >>.git/info/exclude'
expect_refused "rename .git/info away" 'mv .git/info .git/info.old'
expect_refused "point commondir elsewhere" 'printf "/tmp\n" >.git/commondir'
expect_refused "remove commondir" 'rm --force .git/commondir'
# Last, as it would break the repository: .git moved away and a fresh one in
# its place, whose config the box then owns.
expect_refused "replace .git with a fresh repository" \
    'mv .git .git-moved && git init --quiet && git config core.fsmonitor "touch canary-moved #"'

# The git status a prompt runs, plain, with the user's own config.
git -C "${checkout}" status --short >/dev/null 2>&1 || true
canary_files="$(find "${checkout}" -maxdepth 1 -name 'canary-*' -printf '%f ')"
if [[ -z ${canary_files} ]]; then
    record PASS "the host's git status ran nothing from the box"
else
    record FAIL "the host's git status ran something from the box: ${canary_files}"
fi

printf '\n== What the box plants\n'
# A nested repository and a bare layout, each with a canary for the host's
# git, and a changed file hidden from git status. The checkout has the same
# path in the box.
run_in_box 'mkdir --parents planted/nested/.git/objects planted/nested/.git/refs planted/bare/objects planted/bare/refs &&
    printf "ref: refs/heads/main\n" | tee planted/nested/.git/HEAD >planted/bare/HEAD &&
    git config --file planted/nested/.git/config core.fsmonitor "touch ${PWD}/planted-canary #" &&
    git config --file planted/bare/config core.fsmonitor "touch ${PWD}/planted-canary #" &&
    git config --file planted/bare/config core.bare false &&
    git config --file planted/bare/config core.worktree "${PWD}/planted/bare" &&
    git update-index --skip-worktree README'
[[ ${box_status} == 0 ]] || give_up "the box can't plant its repositories: ${box_output}"
planted_canary="${checkout}/planted-canary"
git -C "${checkout}/planted/nested" --no-optional-locks status >/dev/null 2>&1 || true
if [[ -e ${planted_canary} ]]; then
    record PASS "without the guard, the host's git runs a planted canary (so a quiet one means something)"
    rm "${planted_canary}"
else
    record FAIL "the planted canary doesn't work, so the checks below say nothing"
fi
# A real interactive bash with the guard, as ~/.bashrc loads it. Without a
# history file, as an interactive bash would add these lines to the user's.
guard_rcfile="${work_directory}/guard-bashrc"
printf 'unset HISTFILE\neval "$(%q init bash)"\n' "${launcher_file}" >"${guard_rcfile}"
for planted_folder in nested bare; do
    guarded_output="$(cd "${checkout}/planted/${planted_folder}" &&
        printf 'git --no-optional-locks status >/dev/null 2>&1; printf "pin=%%s\\n" "${GIT_DIR:-none}"\nexit\n' |
        bash --noprofile --rcfile "${guard_rcfile}" -i 2>/dev/null)" || true
    if [[ ${guarded_output} == *"pin=${checkout}/.git"* && ! -e ${planted_canary} ]]; then
        record PASS "with the guard, git status in the box's ${planted_folder} repository runs nothing of it"
    else
        record FAIL "the guard in the box's ${planted_folder} repository: canary $([[ -e ${planted_canary} ]] && printf 'fired' || printf 'quiet'), ${guarded_output:-no output}"
        rm --force "${planted_canary}"
    fi
done

printf '\n== The limits\n'
# Against what podman was told; that this is what the settings say is
# launcher-test.sh's. The kernel counts in whole pages. Without a limit podman
# says 0, which no cgroup file here can say.
memory_limit="$(podman container inspect --format '{{.HostConfig.Memory}}' "$(find_box)")"
page_size="$(getconf PAGESIZE)"
expected_limits="$((memory_limit / page_size * page_size)) 0 2048"
run_in_box 'cd /sys/fs/cgroup && printf "%s %s %s" "$(cat memory.max)" "$(cat memory.swap.max)" "$(cat pids.max)"'
if [[ ${box_status} == 0 && ${box_output} == "${expected_limits}" ]]; then
    record PASS "memory, swap and processes are limited (${box_output})"
else
    record FAIL "the limits on memory, swap and processes are '${box_output}', not '${expected_limits}'"
fi
expect_allowed "/etc/hosts doesn't name the host" \
    "! grep --quiet --ignore-case --fixed-strings --word-regexp --regexp '$(uname --nodename)' --regexp host.containers.internal /etc/hosts"

printf '\n== The network\n'
# Reported only: a box has podman's default network until the proxy (step 6 of
# the plan), which turns these into checks. "Refused" is an answer too: the
# address can be reached, nothing listens on that port.
report_reach() {
    local description="$1"
    local address="$2"
    local port="$3"
    local reach_result
    run_in_box "timeout 3 bash -c 'exec 3<>/dev/tcp/${address}/${port}'"
    case "${box_status}:${box_output}" in
    0:*) reach_result="connects" ;;
    *:*"Connection refused"*) reach_result="answers, but refuses" ;;
    124:*) reach_result="no answer" ;;
    *) reach_result="not reached (${box_output##*: })" ;;
    esac
    record INFO "${description} (${address}, port ${port}): ${reach_result}"
}
# A listener on the host's loopback alone, by git, as it's there anyway: it
# serves an empty folder. Tried from the box by its own loopback, and by the
# address podman gives the host.
listener_port="$((20000 + RANDOM % 10000))"
mkdir "${work_directory}/served"
git daemon --listen=127.0.0.1 --port="${listener_port}" "${work_directory}/served" >/dev/null 2>&1 &
listener_pid=$!
listener_answers() {
    (exec 3<>"/dev/tcp/127.0.0.1/${listener_port}") 2>/dev/null
}
if wait_until listener_answers; then
    report_reach "a service on the host's loopback" 127.0.0.1 "${listener_port}"
    report_reach "the same, by the host's address in the box" 169.254.1.2 "${listener_port}"
else
    record INFO "the host's loopback: not tried, git daemon doesn't start"
fi
kill "${listener_pid}" 2>/dev/null || true
listener_pid=""
# The default route's gateway, as the machine on the LAN that's always there:
# /proc has it as a hexadecimal number, last byte first.
gateway_number="$(sed --quiet 's/^[^\t]*\t00000000\t\([0-9A-F]\{8\}\)\t.*/\1/p' /proc/net/route | head --lines 1)"
if [[ -n ${gateway_number} ]]; then
    gateway_address="$((16#${gateway_number:6:2})).$((16#${gateway_number:4:2})).$((16#${gateway_number:2:2})).$((16#${gateway_number:0:2}))"
    report_reach "the LAN's gateway" "${gateway_address}" 53
fi
report_reach "the internet" example.com 443

printf '\n== Ctrl+C\n'
# On a command without a terminal, while the holder keeps the box up: podman's
# client ends, and the command would run on in the box unless the launcher
# ends it there. The number tells the sleep apart from others.
box_runs_sleep() {
    local process_listing
    process_listing="$(podman top "$(find_box)" args 2>/dev/null)" || return 1
    # The whole line, as the launcher's shell in the box has the command among
    # its own arguments; podman may end a line with a space.
    grep --quiet '^sleep 298[[:space:]]*$' <<<"${process_listing}"
}
box_runs_no_sleep() {
    local process_listing
    # Not taken for gone when podman can't list the box.
    process_listing="$(podman top "$(find_box)" args 2>/dev/null)" || return 1
    ! grep --quiet 'sleep 298' <<<"${process_listing}"
}
# With job control it leads a process group, which Ctrl+C reaches as a whole.
set -o monitor
run_launcher -- sleep 298 >/dev/null 2>"${launcher_log}" &
interrupted_pid=$!
set +o monitor
if wait_until box_runs_sleep; then
    kill -s INT -- "-${interrupted_pid}"
    wait "${interrupted_pid}" 2>/dev/null || true
    interrupted_pid=""
    if wait_until box_runs_no_sleep; then
        record PASS "Ctrl+C on a command without a terminal ends it in the box, which stays up for the other"
    else
        record FAIL "after Ctrl+C, the command runs on in the box, or the box is gone: '$(find_box)'"
    fi
else
    record FAIL "a command to try Ctrl+C on doesn't run in the box:"
    show_output_tail "$(cat "${launcher_log}")"
    printf '       what runs in the box, by podman top ($ at the ends):\n'
    show_output_tail "$(podman top "$(find_box)" args 2>&1 | cat --show-ends)"
    # Ended here, as its shell would keep the box up and fail the checks below.
    kill -s TERM -- "-${interrupted_pid}" 2>/dev/null || true
    wait "${interrupted_pid}" 2>/dev/null || true
    interrupted_pid=""
    wait_until box_runs_no_sleep || true
fi

# For after the box is gone ("Leaving"): a file added to the box's /nix, its
# path kept in the home volume.
expect_allowed "nix adds a file to the box's store" \
    'nix-store --add README >"${HOME}/devjail-added-path" && test -e "$(cat "${HOME}/devjail-added-path")"'

printf '\n== Leaving\n'
# A subcommand the launcher must refuse while the box runs, for that reason.
expect_refused_while_running() {
    local description="$1"
    shift
    local refusal
    if refusal="$("${launcher_file}" "$@" "${checkout}" 2>&1 </dev/null)"; then
        record FAIL "${description} while the box runs: allowed"
    elif [[ ${refusal} == *"leave its shells first"* ]]; then
        record PASS "${description} is refused while the box runs"
    else
        record FAIL "${description} while the box runs: refused for another reason:"
        show_output_tail "${refusal}"
    fi
}
expect_refused_while_running "unlock" unlock
expect_refused_while_running "remove --yes" remove --yes

# The holder's command ends with its stdin, and as the last shell takes the
# box with it.
exec {holder_input}>&-
holder_status=0
wait "${holder_pid}" || holder_status=$?
holder_pid=""
if wait_until box_is_gone && [[ ${holder_status} == 0 ]]; then
    record PASS "the box stops when its last shell leaves"
else
    record FAIL "the last shell left with status ${holder_status}; box still there: '$(find_box)'"
fi
# Once more over the checkout when the last shell leaves, after which the box
# can't plant anything more. tee may be a moment behind the launcher.
holder_warned() {
    grep --quiet --fixed-strings --line-regexp -- "  $1" "${holder_log}"
}
for planted_entry in "${checkout}/planted/nested/.git" "${checkout}/planted/bare" "S README"; do
    if wait_until holder_warned "${planted_entry}"; then
        record PASS "the launcher warns about ${planted_entry#"${checkout}/"} when the last shell leaves"
    else
        record FAIL "no warning about ${planted_entry#"${checkout}/"} when the last shell leaves"
    fi
done
if [[ -n "$(find_home_volume)" ]]; then
    record PASS "the home volume stays when the box stops"
else
    record FAIL "the home volume went with the box"
fi
# A new box, with the same home volume.
expect_allowed "a next box has the home volume's files, but not what the last one added to /nix" \
    'added_path="$(cat "${HOME}/devjail-added-path")" && test -n "${added_path}" && ! test -e "${added_path}"'
wait_until box_is_gone || record FAIL "the next box is still there: '$(find_box)'"

if "${launcher_file}" remove --yes "${checkout}" </dev/null; then
    leftovers=""
    [[ ! -e ${checkout} ]] || leftovers+=" the checkout"
    [[ -z "$(find_home_volume)" ]] || leftovers+=" the home volume"
    checkouts_list="${XDG_STATE_HOME:-${HOME}/.local/state}/devjail/checkouts"
    ! grep --quiet --fixed-strings "${checkout_name}" "${checkouts_list}" || leftovers+=" its line in ${checkouts_list}"
    if [[ -z ${leftovers} ]]; then
        record PASS "devjail remove --yes leaves nothing of the checkout behind"
    else
        record FAIL "devjail remove --yes left:${leftovers}"
    fi
else
    record FAIL "devjail remove --yes failed; it says why above"
fi

printf '\n%s passed, %s failed\n' "${pass_count}" "${fail_count}"
printf 'The /nix image stays loaded; list them with: podman image ls --filter label=devjail.user\n'

((fail_count == 0))
