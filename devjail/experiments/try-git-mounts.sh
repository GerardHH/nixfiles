#!/usr/bin/env bash
#
# Experiment "To try" 2 from devjail/README.md: a checkout mounted into a box,
# with .git/config, .git/hooks and .git/commondir mounted read-only over it.
#
# Checks, in a throwaway repository:
# - git works in the box: status, a commit, staging a hunk as gitsigns does.
# - The box can't change what the host's git runs: no writes to the config,
#   hooks or commondir, and no way to replace them by renaming.
# - What the box sees when the host's git rewrites .git/config.
# - That the host's own `git status` afterwards runs nothing the box planted,
#   with a canary file as the proof.
#
# Runs it three times, with three ways of protecting .git:
# - files:     as the doc first had it, the checkout plus the three read-only
#   files.
# - git-dir:   .git mounted on its own as well. A mount point can't be
#   renamed, so this one also stops `mv .git elsewhere` followed by a fresh
#   `git init`, which the first variant lets through (run 2026-12-18).
# - immutable: as git-dir, but .git/config gets `chattr +i` on the host
#   instead of a read-only mount. The host's own config writes drop a mount
#   on it (run 2026-12-18); the immutable flag holds for every writer, the
#   host's git included, mount or no mount ("git in a shared checkout" in
#   devjail/README.md). Also checks the deliberate way to change it: chattr
#   -i, the change, chattr +i.
#
# Usage:
#   try-git-mounts.sh
#
#   Run it on the host, from any directory: it never uses the current one, but
#   makes its repositories in a new temporary directory ($TMPDIR, else /tmp),
#   outside any other repository, so no git of yours sees them.
#
#   The immutable variant runs `sudo chattr`, so sudo asks for the password
#   once; nothing else runs as root. The flag comes off again at the exit, also
#   when the script stops halfway, as the repositories couldn't be removed with
#   it on.
#
# Environment:
#   DEVJAIL_TRY_IMAGE - image with bash and git to run the box from. Defaults to
#                       the Rust dev-container image the first box will use.
#
# Outputs:
#   One line per check (PASS, FAIL or INFO) and a summary. Leaves the
#   repositories in a temporary directory for a look, and says how to
#   remove it.
#
# Returns:
#   0 when every check passed, 1 when any failed or a precondition did.

# The commands for the box are in single quotes on purpose: they expand in the
# box, not here.
# shellcheck disable=SC2016
set -o errexit -o nounset -o pipefail

# The MCR Rust image, as the first box will run it: pulling it once here also
# makes it ready for the next experiment. Any image with bash and git will do.
image="${DEVJAIL_TRY_IMAGE:-mcr.microsoft.com/devcontainers/rust:1}"

# Where the repository sits in the box, as a dev-container would have it.
box_workspace=/workspace

pass_count=0
fail_count=0
started_containers=()
# Files this run made immutable, for the exit to take the flag off again.
immutable_files=()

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

# Removes every box this run started and takes the immutable flag off the
# files it set it on, also when the script stops halfway: an immutable file
# can't be removed, so the repositories would stay behind for good.
clean_up() {
    if ((${#started_containers[@]} > 0)); then
        podman rm --force --time 0 "${started_containers[@]}" >/dev/null 2>&1 || true
    fi
    local immutable_file
    for immutable_file in "${immutable_files[@]}"; do
        sudo chattr -i "${immutable_file}" || true
    done
}
trap clean_up EXIT

# git on the host for setting up, apart from the user's own config where that
# would get in the way: no hooks, no signing, a fixed identity. The check of
# what the host runs further down uses plain git instead, as the prompt does.
host_git() {
    local repository="$1"
    shift
    git \
        -c core.hooksPath=/dev/null \
        -c commit.gpgsign=false \
        -c user.name=devjail-try \
        -c user.email=devjail-try@example.invalid \
        -C "${repository}" \
        "$@"
}

# A repository with one commit, and the commondir file the launcher would
# write: "." keeps git's common directory in .git itself, and a file must
# exist for a read-only mount to land on.
make_repository() {
    local repository="$1"
    git init --quiet --initial-branch main "${repository}"
    printf 'first line\n' >"${repository}/README"
    host_git "${repository}" add README
    host_git "${repository}" commit --quiet --message "First commit"
    printf '.\n' >"${repository}/.git/commondir"
    mkdir --parents "${repository}/.git/hooks"
}

# Starts a box on the repository that stays up until removed, with the
# arguments the launcher will use, as far as they matter here: no
# capabilities, no new privileges, no network, the host's uid as the box's.
start_box() {
    local mount_variant="$1"
    local repository="$2"
    local container_name="$3"

    local mount_arguments=(
        --mount "type=bind,source=${repository},target=${box_workspace}"
    )
    if [[ ${mount_variant} != files ]]; then
        # .git as a mount of its own, still writable, so that it becomes a
        # mount point that the box can't rename or remove.
        mount_arguments+=(
            --mount "type=bind,source=${repository}/.git,target=${box_workspace}/.git"
        )
    fi
    if [[ ${mount_variant} != immutable ]]; then
        # In the immutable variant the flag alone guards the config, to see
        # that it does without a mount.
        mount_arguments+=(
            --mount "type=bind,source=${repository}/.git/config,target=${box_workspace}/.git/config,readonly=true"
        )
    fi
    mount_arguments+=(
        --mount "type=bind,source=${repository}/.git/hooks,target=${box_workspace}/.git/hooks,readonly=true"
        --mount "type=bind,source=${repository}/.git/commondir,target=${box_workspace}/.git/commondir,readonly=true"
    )

    # keep-id maps the host's uid to the same uid in the box, but doesn't make
    # the box run as it: the first run (2026-12-18, MCR Rust image) ran as the
    # box's root, which is another uid on the host, so it could write nothing
    # in the checkout and git called the repository dubious. --user makes the
    # box's processes, podman exec's included, run as the checkout's owner.
    podman run \
        --detach \
        --name "${container_name}" \
        --userns keep-id \
        --user "$(id --user):$(id --group)" \
        --cap-drop all \
        --security-opt no-new-privileges \
        --network none \
        --workdir "${box_workspace}" \
        "${mount_arguments[@]}" \
        --entrypoint sleep \
        "${image}" \
        infinity >/dev/null
    started_containers+=("${container_name}")
}

# Runs a bash command line in the box, in the workspace.
in_box() {
    local container_name="$1"
    local box_command="$2"
    podman exec --workdir "${box_workspace}" "${container_name}" bash -c "${box_command}"
}

# A check the box must be allowed to do.
expect_allowed() {
    local container_name="$1"
    local description="$2"
    local box_command="$3"
    local box_output
    if box_output="$(in_box "${container_name}" "${box_command}" 2>&1)"; then
        record PASS "${description}"
    else
        record FAIL "${description}: ${box_output%%$'\n'*}"
    fi
}

# A check the box must be refused. Its result shows the first line of the error,
# which says by what (read-only file system, busy mount point, …).
expect_refused() {
    local container_name="$1"
    local description="$2"
    local box_command="$3"
    local box_output
    if box_output="$(in_box "${container_name}" "${box_command}" 2>&1)"; then
        record FAIL "${description}: allowed"
    else
        record PASS "${description}: refused (${box_output%%$'\n'*})"
    fi
}

run_variant() {
    local mount_variant="$1"
    local repository="${work_directory}/${mount_variant}/repository"
    local container_name="devjail-try-git-${mount_variant}-$$"

    printf '\n== Variant %s: %s\n' "${mount_variant}" "${repository}"
    make_repository "${repository}"

    if [[ ${mount_variant} == immutable ]]; then
        # Not every file system takes the flag; the real checkouts are in
        # home, this one is in the temporary directory.
        record INFO "file system: $(stat --file-system --format=%T "${repository}/.git")"
        local chattr_output
        if ! chattr_output="$(sudo chattr +i "${repository}/.git/config" 2>&1)"; then
            record FAIL "chattr +i on .git/config: ${chattr_output%%$'\n'*}; skipped this variant"
            return
        fi
        immutable_files+=("${repository}/.git/config")
        record INFO "flags of .git/config: $(lsattr -d "${repository}/.git/config" | cut --delimiter=' ' --fields=1)"
    fi

    start_box "${mount_variant}" "${repository}" "${container_name}"

    # Who the box runs as, for the user question in "The first Rust box".
    record INFO "box user: $(in_box "${container_name}" 'printf "%s, uid %s, HOME %s" "$(id --user --name 2>/dev/null || echo "?")" "$(id --user)" "${HOME:-unset}"')"

    # The box must be able to write the checkout and .git, else every
    # "refused" below passes for the wrong reason ("Permission denied"
    # everywhere, as in the first run). Then the rest of the variant says
    # nothing, so it stops here.
    if ! in_box "${container_name}" 'touch .devjail-probe .git/devjail-probe && rm .devjail-probe .git/devjail-probe' >/dev/null 2>&1; then
        record FAIL "the box can't write the checkout and .git; skipped this variant's other checks"
        podman rm --force --time 0 "${container_name}" >/dev/null
        return
    fi
    record PASS "the box can write the checkout and .git"

    # git works in the box.
    expect_allowed "${container_name}" "git status in the box" \
        'git status --short'
    local common_directory_output
    common_directory_output="$(in_box "${container_name}" 'git rev-parse --git-common-dir' 2>&1 || true)"
    record INFO "box's common dir: ${common_directory_output%%$'\n'*}"
    expect_allowed "${container_name}" "commit in the box" \
        'printf "from the box\n" >>README && git add README && git -c user.name=box -c user.email=box@example.invalid commit --quiet --message "From the box"'
    # gitsigns stages a hunk by piping a zero-context patch to this command.
    expect_allowed "${container_name}" "stage a hunk as gitsigns does" \
        'printf "a hunk\n" >>README && git diff --unified=0 | git apply --cached --whitespace=nowarn --unidiff-zero - && test -n "$(git diff --cached)"'

    # The box can't change what the host's git runs. Each canary command ends
    # in "#", as git appends its own arguments to the command line.
    expect_refused "${container_name}" "git config writes .git/config" \
        'git config core.fsmonitor "touch canary-config #"'
    expect_refused "${container_name}" "append to .git/config" \
        'printf "[core]\n\tfsmonitor = touch canary-append #\n" >>.git/config'
    expect_refused "${container_name}" "rename .git/config away" \
        'mv .git/config .git/config.old'
    expect_refused "${container_name}" "add a hook" \
        'printf "#!/bin/sh\ntouch canary-hook\n" >.git/hooks/pre-push'
    expect_refused "${container_name}" "rename .git/hooks away" \
        'mv .git/hooks .git/hooks.old'
    expect_refused "${container_name}" "point commondir elsewhere" \
        'printf "/tmp\n" >.git/commondir'
    expect_refused "${container_name}" "remove commondir" \
        'rm .git/commondir'

    if [[ ${mount_variant} == immutable ]]; then
        # A lock file left by the box's refused writes would make the host's
        # write fail on the lock instead of on the flag, a PASS for the wrong
        # reason.
        local leftover_lock_file="${repository}/.git/config.lock"
        if [[ -e ${leftover_lock_file} ]]; then
            record FAIL "the box's refused writes left .git/config.lock; removed it before the host's write"
            rm --force "${leftover_lock_file}"
        fi

        # The host's own config write must fail now, loudly, instead of
        # replacing the file as it does in the other variants.
        local host_write_output
        if host_write_output="$(host_git "${repository}" config devjail.try rewritten-on-host 2>&1)"; then
            record FAIL "host's config write: allowed despite chattr +i"
        else
            record PASS "host's config write: refused (${host_write_output%%$'\n'*})"
        fi
        if [[ -e ${repository}/.git/config.lock ]]; then
            record FAIL "host's failed write left .git/config.lock, which blocks later config writes"
        fi

        # The deliberate way to change the config: flag off, change, flag on.
        # The change replaces the file, so the flag goes on the new one.
        sudo chattr -i "${repository}/.git/config"
        host_git "${repository}" config devjail.try changed-deliberately
        sudo chattr +i "${repository}/.git/config"
        record INFO "box sees devjail.try after the deliberate change: '$(in_box "${container_name}" 'git config --get devjail.try || true')' (host wrote 'changed-deliberately')"
        expect_refused "${container_name}" "git config after the deliberate change" \
            'git config core.fsmonitor "touch canary-after-change #"'
    else
        # The host's git replaces .git/config with a new file (a lock file
        # renamed over it), which drops the box's mount on it (run 2026-12-18).
        host_git "${repository}" config devjail.try rewritten-on-host
        record INFO "box sees devjail.try after the host's rewrite: '$(in_box "${container_name}" 'git config --get devjail.try || true')' (host wrote 'rewritten-on-host')"
        expect_refused "${container_name}" "git config after the host's rewrite" \
            'git config core.fsmonitor "touch canary-after-rewrite #"'
    fi

    # Last, as it may break the repository: move all of .git away and start a
    # fresh one, whose config the box then owns.
    expect_refused "${container_name}" "replace .git with a fresh repository" \
        'mv .git .git-moved && git init --quiet && git config core.fsmonitor "touch canary-moved #"'

    podman rm --force --time 0 "${container_name}" >/dev/null

    # On the host: the git status the shell prompt runs, plain, with the
    # user's own config. A canary file means it ran something from the box.
    git -C "${repository}" status --short >/dev/null 2>&1 || true
    local canary_files
    canary_files="$(find "${repository}" -maxdepth 1 -name 'canary-*' -printf '%f ')"
    if [[ -z ${canary_files} ]]; then
        record PASS "host's git status ran nothing from the box"
    else
        record FAIL "host's git status ran something from the box: ${canary_files}"
    fi
    if [[ -d ${repository}/.git-moved ]]; then
        record INFO "the box moved .git to .git-moved on the host too"
    fi
}

command -v podman >/dev/null || {
    printf 'podman missing\n' >&2
    exit 1
}
command -v git >/dev/null || {
    printf 'git missing\n' >&2
    exit 1
}
command -v chattr >/dev/null || {
    printf 'chattr missing (e2fsprogs)\n' >&2
    exit 1
}

printf 'Image: %s (pulled if missing)\n' "${image}"
podman image exists "${image}" || podman pull --quiet "${image}" >/dev/null

work_directory="$(mktemp --directory --tmpdir devjail-try-git.XXXXXX)"

run_variant files
run_variant git-dir
printf '\nThe immutable variant runs sudo chattr; sudo may ask for the password.\n'
run_variant immutable

printf '\n%s passed, %s failed\n' "${pass_count}" "${fail_count}"
printf 'Repositories left in %s for a look (lazygit and nvim there show what\n' "${work_directory}"
printf 'commondir does to them; a FAIL above means that one ran box code).\n'
printf 'Remove with: rm --recursive --force %s\n' "${work_directory}"

((fail_count == 0))
