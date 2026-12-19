#!/usr/bin/env bash
#
# Tests a profile's /nix image the way the launcher will use it: evaluates its
# tag, builds and loads it when podman lacks it, reads its labels, and starts a
# box on it with the launcher's arguments as far as they matter here (no
# capabilities, no new privileges, no network, keep-id with the host's uid).
# In the box it checks that the box's user owns the store, that activate runs
# offline, that a login shell finds nix through the devjail Home Manager
# module, and that each command line given runs in such a shell.
#
# Usage:
#   image-test.sh <image installable> [command line…]
#
#   The installable is a flake output made with lib.devjail.mkNixImage, e.g.
#   `.#nix-image-container` from the root of a checkout. It's evaluated
#   without --impure, as the launcher will. Each command line after it runs
#   in a login shell in the box and must exit with 0, e.g.
#   'nvim --headless +quitall'. Run it on the host; nothing runs as root.
#
# Environment:
#   DEVJAIL_TEST_IMAGE - image to run the box from. Defaults to the Rust
#                        dev-container image the first box will use. Any
#                        image with bash and coreutils will do.
#
# Outputs:
#   One line per check (PASS, FAIL or INFO) and a summary. The box and its home
#   volume are removed at the exit; the /nix image stays loaded, as the
#   launcher would leave it, and the summary says how to remove it.
#
# Returns:
#   0 when every check passed, 1 when any failed or a precondition did, 2 on
#   wrong usage.

# The commands for the box are in single quotes on purpose: they expand in the
# box, not here.
# shellcheck disable=SC2016
set -o errexit -o nounset -o pipefail

if (($# < 1)); then
    sed --quiet '/^# Usage:/,/^# Environment:/p' "${BASH_SOURCE[0]}" | sed '$d; s/^# \{0,1\}//' >&2
    exit 2
fi
image_installable="$1"
shift
login_command_lines=("$@")

# The MCR Rust image, as the first box will run it; the experiments pulled it
# already.
box_base_image="${DEVJAIL_TEST_IMAGE:-mcr.microsoft.com/devcontainers/rust:1}"

# The host's nix with what flakes need, whatever its nix.conf says.
nix_command=(nix --extra-experimental-features 'nix-command flakes')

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

# Prints a log's last lines indented under the FAIL that refers to it.
show_log_tail() {
    local log_file="$1"
    tail --lines 15 "${log_file}" | sed 's/^/       /'
}

# Seconds since a start time from `date +%s.%N`, which unlike bash's
# EPOCHREALTIME doesn't take the locale's decimal comma.
seconds_since() {
    local start_time="$1"
    awk -v start_time="${start_time}" -v end_time="$(date +%s.%N)" \
        'BEGIN { printf "%.1f s", end_time - start_time }'
}

# Ends the run on a failed precondition, with the summary so far.
give_up() {
    local message="$1"
    record FAIL "${message}"
    printf '\n%s passed, %s failed; stopped there\n' "${pass_count}" "${fail_count}"
    exit 1
}

command -v podman >/dev/null || give_up "podman missing"
command -v nix >/dev/null || give_up "nix missing"

work_directory="$(mktemp --directory --tmpdir devjail-image-test.XXXXXX)"
# Names unique to this run, so a second run beside it doesn't collide.
box_name="devjail-image-test-$$"
home_volume="devjail-image-test-home-$$"

# Removes the box and its home volume, also when the script stops halfway.
# The image stays: boxes share it, and the launcher would keep it too.
clean_up() {
    podman rm --force --time 0 "${box_name}" >/dev/null 2>&1 || true
    podman volume rm --force "${home_volume}" >/dev/null 2>&1 || true
}
trap clean_up EXIT

record INFO "$(podman --version), kernel $(uname --kernel-release)"

printf '\n== The image\n'
# The name and tag as podman lists the image, from evaluation alone: what the
# launcher looks up before it builds anything.
evaluate_log="${work_directory}/evaluate.log"
evaluate_start="$(date +%s.%N)"
if image_name="$("${nix_command[@]}" eval --raw "${image_installable}.imageName" 2>"${evaluate_log}")" &&
    image_tag="$("${nix_command[@]}" eval --raw "${image_installable}.imageTag" 2>>"${evaluate_log}")"; then
    nix_image="localhost/${image_name}:${image_tag}"
    record PASS "evaluated the image's tag without --impure ($(seconds_since "${evaluate_start}")): ${nix_image}"
else
    record FAIL "evaluating ${image_installable}; the end of its log:"
    show_log_tail "${evaluate_log}"
    give_up "no image to test"
fi

if podman image exists "${nix_image}"; then
    record INFO "podman has the image already; no build, no load"
else
    build_log="${work_directory}/build.log"
    build_start="$(date +%s.%N)"
    if ! image_stream="$("${nix_command[@]}" build --no-link --print-out-paths "${image_installable}" 2>"${build_log}")"; then
        record FAIL "building ${image_installable}; the end of its log:"
        show_log_tail "${build_log}"
        give_up "no image to test"
    fi
    record PASS "built the image's stream script ($(seconds_since "${build_start}")): ${image_stream}"
    load_log="${work_directory}/load.log"
    load_start="$(date +%s.%N)"
    # The braces open the log once for both sides of the pipe, so neither
    # overwrites what the other wrote.
    if { "${image_stream}" | podman load; } >"${load_log}" 2>&1 && podman image exists "${nix_image}"; then
        record PASS "loaded the image ($(seconds_since "${load_start}"))"
    else
        record FAIL "loading the image as ${nix_image}; the end of its log:"
        show_log_tail "${load_log}"
        give_up "no image to test"
    fi
fi

# One of the image's labels, empty when it's missing.
image_label() {
    local label_name="$1"
    podman image inspect --format "{{index .Labels \"${label_name}\"}}" "${nix_image}"
}
box_user="$(image_label devjail.user)"
box_home="$(image_label devjail.home)"
activation_package="$(image_label devjail.activation-package)"
nix_package="$(image_label devjail.nix)"
# podman prints "<no value>" for a label that isn't there.
if [[ -n ${box_user} && -n ${box_home} && ${activation_package} == /nix/store/* && ${nix_package} == /nix/store/* &&
    "${box_user}${box_home}${activation_package}${nix_package}" != *"<no value>"* ]]; then
    record PASS "the image's labels: user ${box_user}, home ${box_home}"
    record INFO "activation package ${activation_package}, nix ${nix_package}"
else
    give_up "the image lacks its labels: user '${box_user}', home '${box_home}', activation package '${activation_package}', nix '${nix_package}'"
fi

printf '\n== A box on the image\n'
printf 'Base image: %s (pulled if missing)\n' "${box_base_image}"
podman image exists "${box_base_image}" || podman pull --quiet "${box_base_image}" >/dev/null
podman volume create "${home_volume}" >/dev/null
start_log="${work_directory}/start.log"
start_time="$(date +%s.%N)"
# USER and HOME as the profile's, which activate checks, with the home volume
# at that home whatever user the base image has at the uid; --user with the
# host's uid, which keep-id alone doesn't give (docs/devjail.md, "The first
# Rust box"). NIX_REMOTE=local keeps nix on the image's store, without a
# daemon.
if podman run \
    --detach \
    --name "${box_name}" \
    --userns keep-id \
    --user "$(id --user):$(id --group)" \
    --cap-drop all \
    --security-opt no-new-privileges \
    --network none \
    --mount "type=image,source=${nix_image},destination=/nix,subpath=/nix,rw=true" \
    --mount "type=volume,source=${home_volume},target=${box_home}" \
    --env "USER=${box_user}" \
    --env "HOME=${box_home}" \
    --env NIX_REMOTE=local \
    --workdir "${box_home}" \
    --entrypoint sleep \
    "${box_base_image}" \
    infinity >/dev/null 2>"${start_log}"; then
    record INFO "podman run took $(seconds_since "${start_time}")"
else
    record FAIL "podman run failed; its output:"
    show_log_tail "${start_log}"
    give_up "no box to test in"
fi

# Runs a bash command line in the box, in its home, with nothing added to
# PATH. Arguments after the command line reach it as "$1", "$2", …
in_box() {
    local box_command="$1"
    shift
    podman exec --workdir "${box_home}" "${box_name}" bash -c "${box_command}" bash "$@"
}

# A check that must pass in the box, with the last lines of its output on a
# FAIL.
expect_allowed() {
    local description="$1"
    local box_command="$2"
    shift 2
    local check_log="${work_directory}/check-$((pass_count + fail_count)).log"
    if in_box "${box_command}" "$@" >"${check_log}" 2>&1; then
        record PASS "${description}"
    else
        record FAIL "${description}; the end of its output:"
        show_log_tail "${check_log}"
    fi
}

box_uid="$(in_box 'id --user')"
store_owner="$(in_box 'stat --format "%u" /nix/store /nix/var/nix/db/db.sqlite' 2>&1 | sort --unique | tr '\n' ' ' || true)"
if [[ ${store_owner} == "${box_uid} " ]]; then
    record PASS "the box's user (uid ${box_uid}) owns the store and its database"
else
    record FAIL "the box's user (uid ${box_uid}) doesn't own the store and its database: owners ${store_owner}"
fi

# activate calls nix-env and nix-build from PATH: the image's nix, by its
# label, as the launcher will put it there. Timed, as the launcher runs it at
# every start.
activate_log="${work_directory}/activate.log"
activate_start="$(date +%s.%N)"
if in_box 'PATH="$1/bin:${PATH}" "$2/activate"' "${nix_package}" "${activation_package}" >"${activate_log}" 2>&1; then
    record PASS "activate in the box, without network ($(seconds_since "${activate_start}"))"
else
    record FAIL "activate in the box; the end of its log:"
    show_log_tail "${activate_log}"
fi

# From here on, a login shell, as the launcher will start: it must find the
# profile's programs by itself, through the module's .bash_profile and nix.sh
# from the module's nix in the profile.
expect_allowed "a login shell reads .bashrc through the module's .bash_profile" \
    'test -f "${HOME}/.bash_profile" && grep --quiet devjail "${HOME}/.bash_profile"'
found_nix="$(in_box 'bash --login -c "command -v nix"' 2>/dev/null || true)"
if [[ -n ${found_nix} && ${found_nix} != "${nix_package}/bin/nix" ]]; then
    record PASS "a login shell finds nix from the profile: ${found_nix}"
else
    record FAIL "a login shell doesn't find nix from the profile (found '${found_nix}')"
fi
expect_allowed "nix runs in a login shell" \
    'bash --login -c "nix --version"'

for login_command_line in "${login_command_lines[@]}"; do
    # timeout, so a command that waits for a terminal can't hang the test.
    expect_allowed "in a login shell: ${login_command_line}" \
        'timeout 60 bash --login -c "$1"' "${login_command_line}"
done

printf '\n%s passed, %s failed\n' "${pass_count}" "${fail_count}"
printf 'Logs left in %s.\n' "${work_directory}"
printf 'Remove with: rm --recursive --force %s\n' "${work_directory}"
printf 'The /nix image stays loaded; remove with: podman image rm %s\n' "${nix_image}"

((fail_count == 0))
