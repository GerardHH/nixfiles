#!/usr/bin/env bash
#
# Experiment "To try" 7 from devjail/README.md: filling a box's /nix volume
# from the host, then running the profile's activate in the box.
#
# Builds the container profile's activation package on the host, from this
# checkout, plus the nix from the same nixpkgs (activate calls nix-env and
# nix-build from PATH, and the profile doesn't bring one). Then fills a fresh
# podman volume with their closure in two ways, one per variant:
# - host-copy:  as the doc proposes, `nix copy` on the host into the volume's
#   directory. The host's nix then writes into a tree the box can change, so
#   this variant also plants links there from the box and checks whether the
#   next copy follows them out of the volume. It does, for two of the three
#   (run 2026-12-19; "To try" 7 in devjail/README.md has the results).
# - box-import: the host only reads its own store and pipes it into the box,
#   whose nix writes the volume: nix's own closure unpacked with tar and
#   registered with --load-db (as the nix installer does), then the rest with
#   nix-store --export and --import, only the paths the box lacks.
#
# Checks in each, in a box run as the launcher will run it (no capabilities,
# no new privileges, no network, keep-id with the host's uid):
# - The box's user owns the store, so it can read it and write it (the
#   nixfiles box needs to).
# - The box's nix uses the store locally, without a daemon.
# - activate runs, without network, and nvim runs from the profile after it.
#   The home volume sits at /home/ubuntu with USER=ubuntu, as the profile
#   expects, which is the user question in "The first Rust box".
# - Where Home Manager keeps the generation the box last activated, and that
#   the host can read it from the home volume, so the launcher can tell
#   whether a copy is needed without starting the box.
# - What a second fill and a second activate cost when nothing changed.
#
# Usage:
#   try-nix-volume.sh
#
#   Run it on the host, from any directory. It builds from the checkout it sits
#   in (untracked files are invisible to the flake, as for a switch). Nothing
#   runs as root. It adds a few tiny probe files to the host's store, which the
#   next garbage collection removes.
#
# Environment:
#   DEVJAIL_TRY_IMAGE        - image to run the box from. Defaults to the Rust
#                              dev-container image the first box will use.
#   DEVJAIL_TRY_KEEP_VOLUMES - set to 1 to keep the volumes for a look; by
#                              default they're removed at the exit, as each
#                              holds the profile's whole closure.
#
# Outputs:
#   One line per check (PASS, FAIL or INFO) and a summary. Leaves its logs and
#   the planted links' targets in a temporary directory, and says how to
#   remove it.
#
# Returns:
#   0 when every check passed, 1 when any failed or a precondition did.

# The commands for the box are in single quotes on purpose: they expand in the
# box, not here.
# shellcheck disable=SC2016
set -o errexit -o nounset -o pipefail

# The MCR Rust image, as the first box will run it (pulled by try-git-mounts.sh
# already). Any image with bash, tar and coreutils will do.
image="${DEVJAIL_TRY_IMAGE:-mcr.microsoft.com/devcontainers/rust:1}"

# The checkout this script sits in, two folders up.
nixfiles_directory="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)"

# The profile the boxes run today, built for this user and home: activate
# refuses to run when USER or HOME differ.
profile=container
box_user=ubuntu
box_home=/home/ubuntu

# The host's nix with what flakes and `nix copy` need, whatever its nix.conf
# says.
nix_command=(nix --extra-experimental-features 'nix-command flakes')

pass_count=0
fail_count=0
started_containers=()
created_volumes=()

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

# Removes every box this run started and, unless asked to keep them, every
# volume it created, also when the script stops halfway.
clean_up() {
    if ((${#started_containers[@]} > 0)); then
        podman rm --force --time 0 "${started_containers[@]}" >/dev/null 2>&1 || true
    fi
    if ((${#created_volumes[@]} > 0)); then
        if [[ ${DEVJAIL_TRY_KEEP_VOLUMES:-} == 1 ]]; then
            printf 'Volumes kept; remove with: podman volume rm %s\n' "${created_volumes[*]}"
        else
            podman volume rm --force "${created_volumes[@]}" >/dev/null ||
                printf 'Could not remove the volumes; try: podman volume rm --force %s\n' "${created_volumes[*]}"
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

create_volume() {
    local volume_name="$1"
    podman volume create "${volume_name}" >/dev/null
    created_volumes+=("${volume_name}")
}

# The directory on the host that holds a volume's files.
volume_directory() {
    local volume_name="$1"
    podman volume inspect --format '{{.Mountpoint}}' "${volume_name}"
}

# Starts a box that stays up until removed, with the arguments the launcher
# will use as far as they matter here, the nix volume at /nix and the home
# volume at the profile's home. As in try-git-mounts.sh, --user makes the
# box's processes run as the host's uid, which keep-id maps to itself.
# NIX_REMOTE=local: left to choose, a nix that finds no /nix/var/nix (the empty
# volume) and no daemon socket quietly makes a store of its own in
# ~/.local/share/nix/root instead; this way it always takes the one at /nix.
start_box() {
    local container_name="$1"
    local nix_volume="$2"
    local home_volume="$3"
    podman run \
        --detach \
        --name "${container_name}" \
        --userns keep-id \
        --user "$(id --user):$(id --group)" \
        --cap-drop all \
        --security-opt no-new-privileges \
        --network none \
        --mount "type=volume,source=${nix_volume},target=/nix" \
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

# Runs a bash command line in the box, in its home, with the box's nix first
# on PATH (it exists once the volume is filled). Arguments after the command
# line reach it as "$1", "$2", …, so host paths need no quoting into it.
in_box() {
    local container_name="$1"
    local box_command="$2"
    shift 2
    podman exec --workdir "${box_home}" "${container_name}" \
        bash -c 'PATH="$1:${PATH}"; box_command="$2"; shift 2; eval "${box_command}"' \
        bash "${nix_package}/bin" "${box_command}" "$@"
}

# As in_box, with this script's stdin passed on to the command.
in_box_reading() {
    local container_name="$1"
    local box_command="$2"
    shift 2
    podman exec --interactive --workdir "${box_home}" "${container_name}" \
        bash -c 'PATH="$1:${PATH}"; box_command="$2"; shift 2; eval "${box_command}"' \
        bash "${nix_package}/bin" "${box_command}" "$@"
}

# A check the box must be allowed to do. Arguments after the command line
# reach it as in in_box; the first run (2026-12-19) dropped them, so the
# path-info check got an empty path and failed.
expect_allowed() {
    local container_name="$1"
    local description="$2"
    local box_command="$3"
    shift 3
    local box_output
    if box_output="$(in_box "${container_name}" "${box_command}" "$@" 2>&1)"; then
        record PASS "${description}"
    else
        # The last line: nix starts with a warning about the missing network,
        # which hid the error in the first run.
        record FAIL "${description}: ${box_output##*$'\n'}"
    fi
}

# What both variants check in a box whose /nix volume has been filled.
check_box() {
    local container_name="$1"
    local home_volume="$2"

    record INFO "box user: $(in_box "${container_name}" 'printf "%s, uid %s, USER %s, HOME %s" "$(id --user --name 2>/dev/null || echo "?")" "$(id --user)" "${USER}" "${HOME}"')"
    if ! in_box "${container_name}" 'touch "${HOME}/devjail-probe" && rm "${HOME}/devjail-probe"' >/dev/null 2>&1; then
        record FAIL "the box can't write its home volume; skipped this variant's other checks"
        return 1
    fi
    record PASS "the box can write its home volume at ${box_home}"

    # The owner of the store as the box sees it, against the box's own uid:
    # whether the uid mapping and the copied files agree.
    local store_owner
    store_owner="$(in_box "${container_name}" 'stat --format "%u:%g %a" /nix/store' 2>&1 || true)"
    local box_uid
    box_uid="$(in_box "${container_name}" 'id --user')"
    if [[ ${store_owner%%:*} == "${box_uid}" ]]; then
        record PASS "the box's user owns /nix/store (uid:gid mode ${store_owner})"
    else
        record FAIL "the box's user (uid ${box_uid}) doesn't own /nix/store (${store_owner})"
    fi
    record INFO "a store file in the box: $(in_box "${container_name}" 'stat --format "%u:%g %a" "$1"' "${activation_package}/activate" 2>&1 || true)"

    expect_allowed "${container_name}" "nix runs in the box" \
        'nix --version'
    record INFO "box's store: $(in_box "${container_name}" 'nix store info 2>&1 | tr "\n" " "' || true)"
    expect_allowed "${container_name}" "the box's store has the profile's closure registered" \
        'nix path-info --recursive "$1" >/dev/null' "${activation_package}"
    expect_allowed "${container_name}" "the box can add to its store, as the nixfiles box must" \
        'printf "from the box\n" >"${HOME}/devjail-probe" && nix store add "${HOME}/devjail-probe" >/dev/null'
    # Nix's build sandbox wants them, which devjail's seccomp profile will deny
    # ("To try" 3); activate builds one small thing, the user environment.
    record INFO "user namespaces in the box: $(in_box "${container_name}" 'unshare --user true 2>&1 && echo allowed' || true)"

    local activate_start
    activate_start="$(date +%s.%N)"
    if in_box "${container_name}" '"$1/activate" >"${HOME}/activate.log" 2>&1' "${activation_package}"; then
        record PASS "activate in the box, without network ($(seconds_since "${activate_start}"))"
    else
        record FAIL "activate in the box; the end of its log:"
        in_box "${container_name}" 'tail --lines 15 "${HOME}/activate.log"' | sed 's/^/       /'
        return 1
    fi
    local activate_warnings
    activate_warnings="$(in_box "${container_name}" 'grep --ignore-case --max-count 5 --regexp warn --regexp sandbox "${HOME}/activate.log" | tr "\n" " "' || true)"
    record INFO "activate's warnings: ${activate_warnings:-none}"

    expect_allowed "${container_name}" "nvim runs from the profile" \
        '"${HOME}/.nix-profile/bin/nvim" --version >/dev/null'
    # Nothing in the box adds ~/.nix-profile/bin to PATH yet but nixfiles'
    # bashrc, which sources nix.sh from the profile: whether a login shell gets
    # it.
    record INFO "a login shell in the box finds nvim at: $(in_box "${container_name}" 'bash --login -c "command -v nvim" 2>/dev/null' || echo 'nowhere')"

    # The generation the box last activated, as Home Manager records it in
    # the home. Read once in the box and once from the host, without starting
    # the box, which is what the launcher needs to decide on a copy.
    local generation_link=.local/state/home-manager/gcroots/current-home
    local box_generation
    box_generation="$(in_box "${container_name}" 'readlink "${HOME}/$1"' "${generation_link}" 2>&1 || true)"
    if [[ ${box_generation} == "${activation_package}" ]]; then
        record PASS "the box records the activated generation in ~/${generation_link}"
    else
        record FAIL "${generation_link} in the box's home: '${box_generation}', expected ${activation_package}"
    fi
    local host_generation
    host_generation="$(readlink "$(volume_directory "${home_volume}")/${generation_link}" || true)"
    if [[ ${host_generation} == "${activation_package}" ]]; then
        record PASS "the host reads that link from the home volume, with the box stopped or not"
    else
        record FAIL "the host reads '${host_generation}' from the home volume's link"
    fi

    # What every start costs when nothing changed, if the launcher always
    # activates.
    activate_start="$(date +%s.%N)"
    if in_box "${container_name}" '"$1/activate" >"${HOME}/activate-again.log" 2>&1' "${activation_package}"; then
        record INFO "activate again, nothing changed: $(seconds_since "${activate_start}")"
    else
        record FAIL "activate again; the end of its log:"
        in_box "${container_name}" 'tail --lines 15 "${HOME}/activate-again.log"' | sed 's/^/       /'
    fi
}

# Adds a small new file to the host's store and prints its path: a path the
# volume lacks, so a copy has something to write.
new_host_path() {
    local label="$1"
    local probe_file="${work_directory}/probe-${label}"
    printf 'devjail try %s %s %s\n' "${label}" "$$" "$(date +%s.%N)" >"${probe_file}"
    "${nix_command[@]}" store add "${probe_file}"
}

# Lets the box plant a link in the volume that points at a directory on the
# host, then copies a new path in from the host, and looks whether the host's
# nix followed the link and wrote there. The box doesn't know the host's paths,
# but home directories are easy to guess. The plant and restore commands get
# the host's directory as "$1" and the new path's name as "$2".
check_planted_link() {
    local container_name="$1"
    local store_url="$2"
    local description="$3"
    local plant_command="$4"
    local restore_command="$5"
    local target_name="$6"

    local host_target="${work_directory}/host-target/${target_name}"
    mkdir --parents "${host_target}"
    local probe_path
    probe_path="$(new_host_path "${target_name}")"

    local plant_output
    if ! plant_output="$(in_box "${container_name}" "${plant_command}" "${host_target}" "${probe_path##*/}" 2>&1)"; then
        record FAIL "${description}: the box couldn't plant it: ${plant_output%%$'\n'*}"
        return
    fi

    local copy_output
    local copy_result=succeeded
    if ! copy_output="$("${nix_command[@]}" copy --no-check-sigs --to "${store_url}" "${probe_path}" 2>&1)"; then
        copy_result="failed: ${copy_output%%$'\n'*}"
    fi
    local written_files
    written_files="$(find "${host_target}" -mindepth 1 -printf '%P ')"
    if [[ -z ${written_files} ]]; then
        record PASS "${description}: the host's copy wrote nothing outside the volume (the copy ${copy_result})"
    else
        record FAIL "${description}: the host's copy followed it and wrote into ${host_target}: ${written_files:0:200}"
    fi

    in_box "${container_name}" "${restore_command}" "${host_target}" "${probe_path##*/}" >/dev/null 2>&1 || true
}

# The doc's proposal: the host's nix copies into the volume's directory.
run_host_copy() {
    local variant=host-copy
    local nix_volume="devjail-try-nix-${variant}-$$"
    local home_volume="devjail-try-home-${variant}-$$"
    local container_name="devjail-try-nix-${variant}-$$"

    printf '\n== Variant %s: nix copy on the host into the volume\n' "${variant}"
    create_volume "${nix_volume}"
    create_volume "${home_volume}"
    local nix_volume_directory
    nix_volume_directory="$(volume_directory "${nix_volume}")"
    record INFO "volume on the host: ${nix_volume_directory}, owner $(stat --format '%U, mode %a' "${nix_volume_directory}")"

    # The volume is mounted at /nix, so its store is its top-level store/,
    # not the nix/store that `local?root=` would put under it.
    local store_url="local?store=/nix/store&real=${nix_volume_directory}/store&state=${nix_volume_directory}/var/nix&log=${nix_volume_directory}/var/log/nix"
    local copy_log="${work_directory}/${variant}-copy.log"
    local copy_start
    copy_start="$(date +%s.%N)"
    # --no-check-sigs: the generation and nixfiles' derivations are built here,
    # unsigned, and the volume's store would refuse them.
    if "${nix_command[@]}" copy --no-check-sigs --to "${store_url}" "${activation_package}" "${nix_package}" 2>"${copy_log}"; then
        record PASS "nix copy into the volume ($(seconds_since "${copy_start}"), $(du --summarize --human-readable "${nix_volume_directory}" | cut --fields 1))"
    else
        record FAIL "nix copy into the volume; the end of its log:"
        show_log_tail "${copy_log}"
        return
    fi
    record INFO "on the host, store/ is $(stat --format '%U:%G, mode %a' "${nix_volume_directory}/store"), a file in it $(stat --format '%U:%G, mode %a' "${nix_volume_directory}/store/${activation_package##*/}/activate")"

    start_box "${container_name}" "${nix_volume}" "${home_volume}"
    check_box "${container_name}" "${home_volume}" || true

    # The box has written the store's database by now: the host must still
    # be able to copy, and copy nothing.
    copy_start="$(date +%s.%N)"
    if "${nix_command[@]}" copy --no-check-sigs --to "${store_url}" "${activation_package}" "${nix_package}" 2>"${copy_log}"; then
        record PASS "a second nix copy, after the box wrote to the store: nothing to send ($(seconds_since "${copy_start}"))"
    else
        record FAIL "a second nix copy, after the box wrote to the store; the end of its log:"
        show_log_tail "${copy_log}"
    fi
    record INFO "on the host, the store's database is $(stat --format '%U:%G' "${nix_volume_directory}/var/nix/db/db.sqlite" 2>&1)"

    # Last, as they break the box's store: links the box plants for the
    # host's next copy. Each is restored after its check.
    printf -- '-- Links planted by the box, then a copy from the host\n'
    check_planted_link "${container_name}" "${store_url}" \
        "a link at the name of the next store path" \
        'ln --symbolic "$1" "/nix/store/$2"' \
        'rm --force "/nix/store/$2"' \
        store-path
    check_planted_link "${container_name}" "${store_url}" \
        "/nix/var/nix (database, locks) as a link" \
        'mv /nix/var/nix /nix/var/nix-moved && ln --symbolic "$1" /nix/var/nix' \
        'rm /nix/var/nix && mv /nix/var/nix-moved /nix/var/nix' \
        state-directory
    check_planted_link "${container_name}" "${store_url}" \
        "/nix/store as a link" \
        'mv /nix/store /nix/store-moved && ln --symbolic "$1" /nix/store' \
        'rm /nix/store && mv /nix/store-moved /nix/store' \
        store-directory

    podman rm --force --time 0 "${container_name}" >/dev/null
}

# The paths of the profile's closure, nix's own included, that the box's store
# lacks. The box's answer only picks from the host's own list: it goes to
# nix-store --export on the host, so a line the box made up could name a path
# outside the profile's closure, which the box shouldn't see, or an option
# (--option plugin-files <a library in the checkout> would load the box's
# code into the host's nix). grep keeps only the lines that are on the list,
# whole; it finds none when the box lacks nothing, hence the `|| true`.
paths_missing_in_box() {
    local container_name="$1"
    local closure_file="${work_directory}/closure"
    nix-store --query --requisites "${activation_package}" "${nix_package}" >"${closure_file}"
    in_box_reading "${container_name}" 'xargs --no-run-if-empty nix-store --check-validity --print-invalid' <"${closure_file}" |
        grep --fixed-strings --line-regexp --file="${closure_file}" || true
}

# The alternative: the host reads its own store and the box's nix writes the
# volume, so no process on the host touches a file the box can change.
run_box_import() {
    local variant=box-import
    local nix_volume="devjail-try-nix-${variant}-$$"
    local home_volume="devjail-try-home-${variant}-$$"
    local container_name="devjail-try-nix-${variant}-$$"

    printf '\n== Variant %s: the host pipes its store into the box, which imports it\n' "${variant}"
    create_volume "${nix_volume}"
    create_volume "${home_volume}"
    start_box "${container_name}" "${nix_volume}" "${home_volume}"

    record INFO "the empty /nix volume in the box: $(in_box "${container_name}" 'stat --format "%u:%g, mode %a" /nix')"
    if ! in_box "${container_name}" 'touch /nix/devjail-probe && rm /nix/devjail-probe' >/dev/null 2>&1; then
        record FAIL "the box can't write its empty /nix volume; skipped this variant"
        return
    fi

    # Nix's own closure first, as the nix installer puts nix in place: the
    # files with tar, then their registration (hashes, references) loaded
    # into the new store's database. Both read only the host's own store.
    local nix_closure
    mapfile -t nix_closure < <(nix-store --query --requisites "${nix_package}")
    local bootstrap_log="${work_directory}/${variant}-bootstrap.log"
    local import_start
    import_start="$(date +%s.%N)"
    if tar --create --file=- --directory=/ "${nix_closure[@]#/}" 2>"${bootstrap_log}" |
        in_box_reading "${container_name}" 'tar --extract --file=- --directory=/' 2>>"${bootstrap_log}" &&
        nix-store --dump-db "${nix_closure[@]}" 2>>"${bootstrap_log}" |
        in_box_reading "${container_name}" 'nix-store --load-db' >>"${bootstrap_log}" 2>&1; then
        record PASS "nix's own closure unpacked and registered in the box (${#nix_closure[@]} paths, $(seconds_since "${import_start}"))"
    else
        record FAIL "putting nix's own closure in the box; the end of its log:"
        show_log_tail "${bootstrap_log}"
        return
    fi

    # The rest: only the paths the box lacks travel. require-sigs is off for
    # the import, as the host's own builds are unsigned; the box takes what
    # the host sends anyway.
    local import_log="${work_directory}/${variant}-import.log"
    local missing_paths
    import_start="$(date +%s.%N)"
    mapfile -t missing_paths < <(paths_missing_in_box "${container_name}")
    if ((${#missing_paths[@]} == 0)); then
        record FAIL "the box lacks none of the profile's paths before any import"
    elif nix-store --export "${missing_paths[@]}" 2>"${import_log}" |
        in_box_reading "${container_name}" 'nix-store --option require-sigs false --import >/dev/null' 2>>"${import_log}"; then
        record PASS "the rest imported into the box (${#missing_paths[@]} paths, $(seconds_since "${import_start}"), $(du --summarize --human-readable "$(volume_directory "${nix_volume}")" | cut --fields 1))"
    else
        record FAIL "importing the rest into the box; the end of its log:"
        show_log_tail "${import_log}"
        return
    fi

    check_box "${container_name}" "${home_volume}" || true

    # What a start costs when nothing changed: the check for missing paths.
    import_start="$(date +%s.%N)"
    mapfile -t missing_paths < <(paths_missing_in_box "${container_name}")
    if ((${#missing_paths[@]} == 0)); then
        record PASS "a second fill finds nothing to send ($(seconds_since "${import_start}"))"
    else
        record FAIL "a second fill still finds ${#missing_paths[@]} paths missing, e.g. ${missing_paths[0]}"
    fi

    podman rm --force --time 0 "${container_name}" >/dev/null
}

command -v podman >/dev/null || {
    printf 'podman missing\n' >&2
    exit 1
}
command -v nix >/dev/null || {
    printf 'nix missing\n' >&2
    exit 1
}

printf 'Image: %s (pulled if missing)\n' "${image}"
podman image exists "${image}" || podman pull --quiet "${image}" >/dev/null

work_directory="$(mktemp --directory --tmpdir devjail-try-nix.XXXXXX)"

# Built in nix's sandbox on the host, as a host switch builds; this activates
# nothing here.
printf 'Building the %s profile and its nix from %s\n' "${profile}" "${nixfiles_directory}"
activation_package="$("${nix_command[@]}" build --no-link --print-out-paths \
    "${nixfiles_directory}#homeConfigurations.${profile}.activationPackage")"
nix_package="$("${nix_command[@]}" build --no-link --print-out-paths \
    "${nixfiles_directory}#homeConfigurations.${profile}.pkgs.nix.out")"
record INFO "activation package: ${activation_package}"
record INFO "its nix: ${nix_package}"
record INFO "closure of both: $(nix-store --query --requisites "${activation_package}" "${nix_package}" | wc --lines) paths, $("${nix_command[@]}" path-info --closure-size --human-readable "${activation_package}" | awk '{ $1 = ""; print substr($0, 2) }') without nix"

run_host_copy
run_box_import

printf '\n%s passed, %s failed\n' "${pass_count}" "${fail_count}"
printf 'Logs and the targets of the planted links left in %s.\n' "${work_directory}"
printf 'Remove with: rm --recursive --force %s\n' "${work_directory}"

((fail_count == 0))
