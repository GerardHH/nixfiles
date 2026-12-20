#!/usr/bin/env bash
#
# Experiment "To try" 8 from devjail/README.md: a box's /nix as an image built
# by Nix (nix-image.nix beside this script), mounted read-write at /nix,
# instead of a volume the host fills ("To try" 7, try-nix-volume.sh).
#
# podman keeps the image and each container's writes in its own storage, like
# any container's root, so no process on the host touches files a box can
# change, and boxes can share one image: each writes to a layer of its own.
#
# Checks, in boxes run as the launcher will run them (no capabilities, no new
# privileges, no network, keep-id with the host's uid):
# - The image mount with `subpath=/nix` and `rw=true` works, and the box sees
#   /nix/store, not /nix/nix/store.
# - The box's user owns the store and can write it; activate runs, and nvim
#   after it. The first run (2026-12-19) built the image's files as uid 1000,
#   which the box saw as 999, so all of this failed; they're root's now (why
#   in nix-image.nix). The home volume sits at /home/ubuntu with USER=ubuntu, as in
#   try-nix-volume.sh.
# - What a box adds to its /nix stays in its container: another box on the
#   same image doesn't see it, a stop and start keeps it, a new container
#   doesn't have it, and needs activate again before the profile works. The
#   second run (2026-12-19) found that a stop already loses it: podman drops
#   an image mount's writes when the container stops, so that check fails.
# - What it costs: building and loading the image, loading it again, starting
#   a container on it (keep-id may make podman copy the image's files for the
#   mapping), and an update with one changed path: how many of its layers come
#   anew and how much storage that adds.
#
# Usage:
#   try-nix-image.sh
#
#   Run it on the host, from any directory. It builds from the checkout it sits
#   in (untracked files are invisible to the flake, as for a switch). Nothing
#   runs as root.
#
# Environment:
#   DEVJAIL_TRY_IMAGE       - image to run the box from. Defaults to the Rust
#                             dev-container image the first box will use.
#   DEVJAIL_TRY_KEEP_IMAGES - set to 1 to keep the two /nix images for a look;
#                             by default they're removed at the exit.
#
# Outputs:
#   One line per check (PASS, FAIL or INFO) and a summary. Leaves its logs in a
#   temporary directory, and says how to remove it.
#
# Returns:
#   0 when every check passed, 1 when any failed or a precondition did.

# The commands for the box are in single quotes on purpose: they expand in the
# box, not here.
# shellcheck disable=SC2016
set -o errexit -o nounset -o pipefail

# The MCR Rust image, as the first box will run it (pulled by the earlier
# experiments already). Any image with bash and coreutils will do.
image="${DEVJAIL_TRY_IMAGE:-mcr.microsoft.com/devcontainers/rust:1}"

# This script's folder, which holds nix-image.nix, and the checkout two folders
# up, which the image is built from.
experiments_directory="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
nixfiles_directory="$(cd -- "${experiments_directory}/../.." && pwd)"

# The profile's user and home: activate refuses to run when USER or HOME
# differ.
box_user=ubuntu
box_home=/home/ubuntu

# The host's nix with what flakes need, whatever its nix.conf says.
nix_command=(nix --extra-experimental-features 'nix-command flakes')

pass_count=0
fail_count=0
started_containers=()
created_volumes=()
loaded_images=()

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

# Removes every box and volume this run created and, unless asked to keep
# them, the images it loaded, also when the script stops halfway.
clean_up() {
    if ((${#started_containers[@]} > 0)); then
        podman rm --force --time 0 "${started_containers[@]}" >/dev/null 2>&1 || true
    fi
    if ((${#created_volumes[@]} > 0)); then
        podman volume rm --force "${created_volumes[@]}" >/dev/null 2>&1 || true
    fi
    if ((${#loaded_images[@]} > 0)); then
        if [[ ${DEVJAIL_TRY_KEEP_IMAGES:-} == 1 ]]; then
            printf 'Images kept; remove with: podman image rm %s\n' "${loaded_images[*]}"
        else
            podman image rm --force "${loaded_images[@]}" >/dev/null ||
                printf 'Could not remove the images; try: podman image rm --force %s\n' "${loaded_images[*]}"
        fi
    fi
}
trap clean_up EXIT

# Seconds since a start time from `date +%s.%N`, which unlike bash's
# EPOCHREALTIME doesn't take the locale's decimal comma.
seconds_since() {
    local start_time="$1"
    awk -v start_time="${start_time}" -v end_time="$(date +%s.%N)" \
        'BEGIN { printf "%.1f s", end_time - start_time }'
}

# The Nix expression for the image, with or without the one extra path.
image_expression() {
    local extra_text="$1"
    local extra_argument=null
    if [[ -n ${extra_text} ]]; then
        extra_argument="\"${extra_text}\""
    fi
    printf 'import %s/nix-image.nix { nixfilesDirectory = "%s"; extraText = %s; }' \
        "${experiments_directory}" "${nixfiles_directory}" "${extra_argument}"
}

# The image's name and tag as podman will list it, from evaluation alone.
image_reference() {
    local extra_text="$1"
    "${nix_command[@]}" eval --impure --raw --expr \
        "let image = $(image_expression "${extra_text}"); in \"localhost/\${image.imageName}:\${image.imageTag}\""
}

# Builds the image's stream script and prints its path.
build_image_stream() {
    local extra_text="$1"
    "${nix_command[@]}" build --impure --no-link --print-out-paths --expr "$(image_expression "${extra_text}")"
}

# The size podman's images take together, as `podman system df` gives it.
images_size() {
    podman system df --format '{{range .}}{{if eq .Type "Images"}}{{.Size}}{{end}}{{end}}'
}

# The image's layers, one digest per line.
image_layers() {
    local image_reference="$1"
    podman image inspect --format '{{range .RootFS.Layers}}{{println .}}{{end}}' "${image_reference}"
}

create_volume() {
    local volume_name="$1"
    podman volume create "${volume_name}" >/dev/null
    created_volumes+=("${volume_name}")
}

# Starts a box that stays up until removed, with the arguments the launcher
# will use as far as they matter here: the image's /nix at /nix, writable into
# the container's own layer, and the home volume at the profile's home. As in
# try-nix-volume.sh: --user with the host's uid, NIX_REMOTE=local.
start_box() {
    local container_name="$1"
    local nix_image="$2"
    local home_volume="$3"
    podman run \
        --detach \
        --name "${container_name}" \
        --userns keep-id \
        --user "$(id --user):$(id --group)" \
        --cap-drop all \
        --security-opt no-new-privileges \
        --network none \
        --mount "type=image,source=${nix_image},destination=/nix,subpath=/nix,rw=true" \
        --mount "type=volume,source=${home_volume},target=${box_home}" \
        --env "USER=${box_user}" \
        --env "HOME=${box_home}" \
        --env 'NIX_CONFIG=experimental-features = nix-command' \
        --env NIX_REMOTE=local \
        --workdir "${box_home}" \
        --entrypoint sleep \
        "${image}" \
        infinity >/dev/null
    started_containers+=("${container_name}")
}

# Starts a box as start_box does, records how long podman took, and prints
# nothing; a FAIL ends the script, as every later check needs the box.
start_box_timed() {
    local container_name="$1"
    local nix_image="$2"
    local home_volume="$3"
    local description="$4"
    local start_log="${work_directory}/${container_name}-start.log"
    local start_time
    start_time="$(date +%s.%N)"
    if start_box "${container_name}" "${nix_image}" "${home_volume}" 2>"${start_log}"; then
        record INFO "${description}: podman run took $(seconds_since "${start_time}")"
    else
        record FAIL "${description}: podman run failed; its output:"
        show_log_tail "${start_log}"
        exit 1
    fi
}

# Runs a bash command line in the box, in its home, with the box's nix first
# on PATH. Arguments after the command line reach it as "$1", "$2", …
in_box() {
    local container_name="$1"
    local box_command="$2"
    shift 2
    podman exec --workdir "${box_home}" "${container_name}" \
        bash -c 'PATH="$1:${PATH}"; box_command="$2"; shift 2; eval "${box_command}"' \
        bash "${nix_package}/bin" "${box_command}" "$@"
}

# A check the box must be allowed to do, with the last line of its output on
# a FAIL: nix starts with a warning about the missing network.
expect_allowed() {
    local container_name="$1"
    local description="$2"
    local box_command="$3"
    shift 3
    local box_output
    if box_output="$(in_box "${container_name}" "${box_command}" "$@" 2>&1)"; then
        record PASS "${description}"
    else
        record FAIL "${description}: ${box_output##*$'\n'}"
    fi
}

# A check whose command must fail in the box.
expect_failing() {
    local container_name="$1"
    local description="$2"
    local box_command="$3"
    shift 3
    if in_box "${container_name}" "${box_command}" "$@" >/dev/null 2>&1; then
        record FAIL "${description}: it succeeded"
    else
        record PASS "${description}"
    fi
}

# Runs activate in the box, timed, with the end of its log on a FAIL.
activate_in_box() {
    local container_name="$1"
    local description="$2"
    local activate_start
    activate_start="$(date +%s.%N)"
    if in_box "${container_name}" '"$1/activate" >"${HOME}/activate.log" 2>&1' "${activation_package}"; then
        record PASS "${description} ($(seconds_since "${activate_start}"))"
    else
        record FAIL "${description}; the end of its log:"
        in_box "${container_name}" 'tail --lines 15 "${HOME}/activate.log"' | sed 's/^/       /'
        return 1
    fi
}

command -v podman >/dev/null || {
    printf 'podman missing\n' >&2
    exit 1
}
command -v nix >/dev/null || {
    printf 'nix missing\n' >&2
    exit 1
}

work_directory="$(mktemp --directory --tmpdir devjail-try-image.XXXXXX)"

# The doc says 4.9.3 in places; the subpath option needs a newer one.
record INFO "$(podman --version), storage driver $(podman info --format '{{.Store.GraphDriverName}}'), kernel $(uname --kernel-release)"

printf 'Image: %s (pulled if missing)\n' "${image}"
podman image exists "${image}" || podman pull --quiet "${image}" >/dev/null

# The paths activate and the box's PATH need, for the checks.
printf 'Building the container profile and its nix from %s\n' "${nixfiles_directory}"
activation_package="$("${nix_command[@]}" build --no-link --print-out-paths \
    "${nixfiles_directory}#homeConfigurations.container.activationPackage")"
nix_package="$("${nix_command[@]}" build --no-link --print-out-paths \
    "${nixfiles_directory}#homeConfigurations.container.pkgs.nix.out")"
record INFO "activation package: ${activation_package}"

printf '\n== The image\n'
build_log="${work_directory}/build.log"
build_start="$(date +%s.%N)"
if ! nix_image_stream="$(build_image_stream "" 2>"${build_log}")"; then
    record FAIL "building the image; the end of its log:"
    show_log_tail "${build_log}"
    exit 1
fi
nix_image="$(image_reference "")"
record PASS "built the image's stream script ($(seconds_since "${build_start}")): ${nix_image}"

images_size_before="$(images_size)"
load_log="${work_directory}/load.log"
load_start="$(date +%s.%N)"
# The braces open the log once for both sides of the pipe, so neither
# overwrites what the other wrote.
if ! { "${nix_image_stream}" | podman load; } >"${load_log}" 2>&1; then
    record FAIL "loading the image; the end of its log:"
    show_log_tail "${load_log}"
    exit 1
fi
loaded_images+=("${nix_image}")
if podman image exists "${nix_image}"; then
    record PASS "loaded the image ($(seconds_since "${load_start}"); podman's images took ${images_size_before}, now $(images_size)), $(image_layers "${nix_image}" | wc --lines) layers"
else
    record FAIL "podman load ran, but podman has no ${nix_image}; the end of its log:"
    show_log_tail "${load_log}"
    exit 1
fi
# What a launcher that always loads would pay, against `podman image exists`.
load_start="$(date +%s.%N)"
"${nix_image_stream}" 2>/dev/null | podman load >/dev/null 2>&1 || true
record INFO "loading the same image again: $(seconds_since "${load_start}")"

printf '\n== A box on the image\n'
first_home_volume="devjail-try-image-home-first-$$"
create_volume "${first_home_volume}"
first_box="devjail-try-image-first-$$"
start_box_timed "${first_box}" "${nix_image}" "${first_home_volume}" "the first box"

expect_allowed "${first_box}" "the box sees /nix/store and /nix/var, not /nix/nix" \
    'test -d /nix/store && test -d /nix/var/nix/db && test ! -e /nix/nix'
store_owner="$(in_box "${first_box}" 'stat --format "%u:%g %a" /nix/store' 2>&1 || true)"
database_owner="$(in_box "${first_box}" 'stat --format "%u:%g %a" /nix/var/nix/db/db.sqlite' 2>&1 || true)"
box_uid="$(in_box "${first_box}" 'id --user')"
if [[ ${store_owner%%:*} == "${box_uid}" && ${database_owner%%:*} == "${box_uid}" ]]; then
    record PASS "the box's user owns the store (${store_owner}) and its database (${database_owner})"
else
    record FAIL "the box's user (uid ${box_uid}) doesn't own the store (${store_owner}) or its database (${database_owner})"
fi
expect_allowed "${first_box}" "nix runs in the box" \
    'nix --version'
expect_allowed "${first_box}" "the box's store has the profile's closure registered" \
    'nix path-info --recursive "$1" >/dev/null' "${activation_package}"
# Before the box adds anything, to compare with the updated image's.
first_path_count="$(in_box "${first_box}" 'registered_paths="$(nix path-info --all 2>/dev/null)" && printf "%s\n" "${registered_paths}" | wc --lines' || echo "unknown, as nix path-info failed")"
record INFO "paths registered in the image's store: ${first_path_count}"
added_path="$(in_box "${first_box}" 'printf "added in the first box %s\n" "$1" >"${HOME}/devjail-probe" && nix store add "${HOME}/devjail-probe" 2>/dev/null' "$$" || true)"
if [[ ${added_path} == /nix/store/* ]]; then
    record PASS "the box can add to its store: ${added_path}"
else
    record FAIL "the box can't add to its store: ${added_path##*$'\n'}"
    # Else they're skipped without a word, as in the first run.
    record INFO "skipped: the checks of what a box adds, which need that path"
fi
activate_in_box "${first_box}" "activate in the box, without network" || true
expect_allowed "${first_box}" "nvim runs from the profile" \
    '"${HOME}/.nix-profile/bin/nvim" --version >/dev/null'
activate_in_box "${first_box}" "activate again, nothing changed" || true

printf '\n== A second box on the same image\n'
second_home_volume="devjail-try-image-home-second-$$"
create_volume "${second_home_volume}"
second_box="devjail-try-image-second-$$"
start_box_timed "${second_box}" "${nix_image}" "${second_home_volume}" "the second box"
if [[ ${added_path} == /nix/store/* ]]; then
    expect_failing "${second_box}" "the second box doesn't see the path the first added" \
        'test -e "$1" || nix path-info "$1"' "${added_path}"
fi
activate_in_box "${second_box}" "activate in the second box" || true
podman rm --force --time 0 "${second_box}" >/dev/null

printf '\n== The first box stopped, then replaced\n'
podman stop --time 0 "${first_box}" >/dev/null
podman start "${first_box}" >/dev/null
if [[ ${added_path} == /nix/store/* ]]; then
    expect_allowed "${first_box}" "after a stop and start, the box still has the path it added" \
        'test -e "$1" && nix path-info "$1" >/dev/null' "${added_path}"
fi
podman rm --force --time 0 "${first_box}" >/dev/null
# The same home volume, a new container: what a launcher that removes its box
# at the exit gets at the next start.
replaced_box="devjail-try-image-replaced-$$"
start_box_timed "${replaced_box}" "${nix_image}" "${first_home_volume}" "the first box's replacement"
if [[ ${added_path} == /nix/store/* ]]; then
    expect_failing "${replaced_box}" "a new container doesn't have the path the old one added" \
        'test -e "$1"' "${added_path}"
fi
# The user environment that activate built lived in the old container's
# layer; the home's links into it now point nowhere.
if in_box "${replaced_box}" '"${HOME}/.nix-profile/bin/nvim" --version' >/dev/null 2>&1; then
    record INFO "before activate, nvim runs in the new container too"
else
    record INFO "before activate, nvim doesn't run in the new container: the launcher activates on every new one"
fi
activate_in_box "${replaced_box}" "activate in the new container" || true
expect_allowed "${replaced_box}" "nvim runs from the profile after that" \
    '"${HOME}/.nix-profile/bin/nvim" --version >/dev/null'
podman rm --force --time 0 "${replaced_box}" >/dev/null

printf '\n== An update: the same image with one more path\n'
build_start="$(date +%s.%N)"
if ! updated_image_stream="$(build_image_stream "update $$" 2>"${build_log}")"; then
    record FAIL "building the updated image; the end of its log:"
    show_log_tail "${build_log}"
    exit 1
fi
updated_image="$(image_reference "update $$")"
record INFO "built the updated image's stream script ($(seconds_since "${build_start}")): ${updated_image}"
images_size_before="$(images_size)"
load_start="$(date +%s.%N)"
if { "${updated_image_stream}" | podman load; } >"${load_log}" 2>&1 &&
    podman image exists "${updated_image}"; then
    loaded_images+=("${updated_image}")
    record PASS "loaded the updated image ($(seconds_since "${load_start}"); podman's images took ${images_size_before}, now $(images_size))"
else
    record FAIL "loading the updated image; the end of its log:"
    show_log_tail "${load_log}"
    exit 1
fi
# Layers both images have, which podman stores once.
shared_layers="$(comm -12 <(image_layers "${nix_image}" | sort) <(image_layers "${updated_image}" | sort) | wc --lines)"
record INFO "the update shares ${shared_layers} of its $(image_layers "${updated_image}" | wc --lines) layers with the first image"

updated_home_volume="devjail-try-image-home-updated-$$"
create_volume "${updated_home_volume}"
updated_box="devjail-try-image-updated-$$"
start_box_timed "${updated_box}" "${updated_image}" "${updated_home_volume}" "a box on the updated image"
# The extra path has no references, so the update registers one path more.
updated_path_count="$(in_box "${updated_box}" 'registered_paths="$(nix path-info --all 2>/dev/null)" && printf "%s\n" "${registered_paths}" | wc --lines' || echo "unknown, as nix path-info failed")"
if [[ ${updated_path_count} == "$((first_path_count + 1))" ]]; then
    record PASS "the updated image registers one path more (${updated_path_count})"
else
    record FAIL "the updated image registers ${updated_path_count} paths, the first ${first_path_count}"
fi
activate_in_box "${updated_box}" "activate on the updated image" || true
podman rm --force --time 0 "${updated_box}" >/dev/null

printf '\n%s passed, %s failed\n' "${pass_count}" "${fail_count}"
printf 'Logs left in %s.\n' "${work_directory}"
printf 'Remove with: rm --recursive --force %s\n' "${work_directory}"

((fail_count == 0))
