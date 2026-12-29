#!/usr/bin/env bash
#
# Prepares a first-pass review of the checked-out branch, as part of the
# first-pass-review skill: stops early when the review can't be trusted, finds
# where the branch left its target branch, and prints what the review covers.
#
# Usage:
#   review-scope.sh <target-branch>
#
# Arguments:
#   target-branch - the branch the merge request goes into (main, master or a
#                   feature branch), with or without `origin/`.
#
# Outputs:
#   stdout: the scope as Markdown sections: Scope, Commits, Files, Changed
#           lines, Build, Skip candidates.
#   stderr: why it stopped, and warnings.
#
# Returns:
#   0 when the review can go ahead; 1 when it stopped early (detached HEAD,
#   working tree not clean, checkout behind the request, unknown target,
#   nothing to review); 2 on wrong usage; 3 when git doesn't ignore
#   `.review-notes.md` here (stderr names the exclude file to add it to).

set -o errexit -o nounset -o pipefail

if [[ $# -ne 1 ]]; then
    echo "Usage: review-scope.sh <target-branch>" >&2
    exit 2
fi
# `origin/main` and `main` name the same target; the remote is added below.
target_name=${1#origin/}

repository_root=$(git rev-parse --show-toplevel)
cd "$repository_root"

# Early exit on a detached HEAD: the review needs the merge request's branch
# checked out, with its upstream, to check the checkout is up to date.
if [[ -z $(git branch --show-current) ]]; then
    echo "Stopped: HEAD is detached; check out the merge request's branch" >&2
    exit 1
fi

# Early exit when the notes file wouldn't be ignored: it would show up as
# untracked, could be committed by accident, and would trip the clean-tree
# check below on the next run. The global ignore in nixfiles covers it on the
# host, but a dev-container has no nixfiles. Its own exit status, so the
# skill can offer to add it to the clone's exclude file (never committed,
# unlike `.gitignore`); this script itself changes nothing.
if ! git check-ignore --quiet .review-notes.md; then
    exclude_file=$(git rev-parse --path-format=absolute --git-path info/exclude)
    echo "Stopped: git doesn't ignore .review-notes.md here; add it to $exclude_file" >&2
    exit 3
fi

# Early exit on a dirty tree: the review reads the branch from the working
# tree, so local edits or stray files would be reviewed as the author's.
# Ignored files don't count, so an earlier `.review-notes.md` (ignored, as
# checked above) doesn't stop the next run.
working_tree_status=$(git status --porcelain)
if [[ -n $working_tree_status ]]; then
    echo "Stopped: the working tree isn't clean. Commit, stash or remove these first:" >&2
    echo "$working_tree_status" >&2
    exit 1
fi

# Fetch, so the merge base isn't taken from a stale copy of the target: with an
# old origin/main, whatever was merged into main since would show up as the
# branch's changes. It also updates the branch's own upstream for the check
# below. Without network the review goes on with what's there.
if git remote get-url origin >/dev/null 2>&1; then
    if ! git fetch --quiet origin; then
        echo "Warning: fetching origin failed; using the refs as they are" >&2
    fi
fi

# The remote's copy of the target first: a local branch of the same name may
# be one that hasn't been pulled in a while.
if git rev-parse --verify --quiet "refs/remotes/origin/$target_name" >/dev/null; then
    target_ref=origin/$target_name
elif git rev-parse --verify --quiet "refs/heads/$target_name" >/dev/null; then
    target_ref=$target_name
else
    echo "Stopped: no branch '$target_name', neither on origin nor local" >&2
    # Branches whose name contains the argument, ignoring case: a ticket ID
    # like `US184208` then finds `US184208_MFR_Backup`, saving a round trip.
    # Listed only, never picked: the target is the one thing not to guess.
    # `origin/HEAD` is an alias of the default branch, not a branch of its own.
    mapfile -t close_matches < <(
        git branch --all --ignore-case --list "*$target_name*" --format='%(refname:short)' |
            grep --invert-match --line-regexp --fixed-strings 'origin/HEAD' |
            head --lines=10
    )
    if ((${#close_matches[@]} > 0)); then
        echo "Branches with '$target_name' in their name:" >&2
        printf -- '- %s\n' "${close_matches[@]}" >&2
    fi
    exit 1
fi

# Early exit when the checkout lags the merge request: the review would miss
# the author's latest commits. Commits only the checkout has get a warning
# instead.
if upstream_ref=$(git rev-parse --abbrev-ref --symbolic-full-name '@{upstream}' 2>/dev/null); then
    read -r behind_count ahead_count < <(git rev-list --left-right --count "$upstream_ref...HEAD")
    if ((behind_count > 0)); then
        echo "Stopped: the checkout is $behind_count commit(s) behind $upstream_ref; pull first" >&2
        exit 1
    fi
    if ((ahead_count > 0)); then
        echo "Warning: $ahead_count local commit(s) not on $upstream_ref are reviewed too" >&2
    fi
else
    echo "Warning: the branch has no upstream; can't check it's up to date" >&2
fi

# Where the branch left the target. Diffing against the target's tip instead
# would count the target's newer commits as the branch's changes.
merge_base=$(git merge-base "$target_ref" HEAD)
commit_count=$(git rev-list --count "$merge_base..HEAD")
if ((commit_count == 0)); then
    echo "Stopped: HEAD has no commits that $target_ref lacks" >&2
    exit 1
fi

# awk gets `-F`, not `--field-separator`: Ubuntu's awk is mawk, which has no
# long options.
#
# Plain diff output whatever the user's git config says: no colour, no
# external diff tool, fixed a/ and b/ prefixes for the parsing below.
plain_diff=(git diff --no-color --no-ext-diff --find-renames --src-prefix=a/ --dst-prefix=b/)

# Totals for the Scope section: numstat gives "added removed path" per file,
# with "-" for binary files.
read -r file_count added_total removed_total < <(
    "${plain_diff[@]}" --numstat "$merge_base" HEAD |
        awk '{ files++; if ($1 != "-") { added += $1; removed += $2 } }
             END { print files + 0, added + 0, removed + 0 }'
)

echo "## Scope"
echo
echo "- Branch: $(git branch --show-current) at $(git rev-parse --short HEAD)"
echo "- Target: $target_ref"
echo "- Merge base: $(git rev-parse --short "$merge_base")"
echo "- Size: $commit_count commit(s), $file_count file(s), +$added_total -$removed_total"
echo
echo "## Commits"
echo
# Oldest first, as the author made them.
git log --reverse --format='- %h %s' "$merge_base..HEAD"
echo
echo "## Files"
echo
# Status letter (A added, M modified, D deleted, Rnn renamed) beside the
# line counts, so deleted and renamed files stand out.
paste <("${plain_diff[@]}" --name-status "$merge_base" HEAD | cut --fields=1) \
    <("${plain_diff[@]}" --numstat "$merge_base" HEAD) |
    awk -F '\t' '{
        # numstat gives "-" for both counts of a binary file.
        line_counts = ($2 == "-") ? "binary" : "+" $2 " -" $3
        printf "- %s %s %s\n", $1, line_counts, $4
    }'
echo
echo "## Changed lines"
echo
echo "Lines on the branch's side, per file: the lines to review and to keep"
echo "tool warnings to. Files with only removals aren't listed."
echo
# From the hunk headers of a zero-context diff: `@@ -a,b +c,d @@` covers lines
# c to c+d-1 on the branch's side; a missing ,d means one line, and d = 0 means
# the hunk only removes lines.
"${plain_diff[@]}" --unified=0 "$merge_base" HEAD |
    awk '
        /^\+\+\+ / {
            changed_path = substr($0, 7)
            if ($0 == "+++ /dev/null") changed_path = ""
            next
        }
        /^@@ / && changed_path != "" {
            match($0, /\+[0-9]+(,[0-9]+)?/)
            split(substr($0, RSTART + 1, RLENGTH - 1), hunk_parts, ",")
            first_line = hunk_parts[1]
            line_count = (2 in hunk_parts) ? hunk_parts[2] : 1
            if (line_count == 0) next
            line_range = (line_count == 1) ? first_line : first_line "-" (first_line + line_count - 1)
            # Test membership before reading the element: reading it creates
            # it, which made every first range start with ", ".
            if (changed_path in ranges_by_path) {
                ranges_by_path[changed_path] = ranges_by_path[changed_path] ", " line_range
            } else {
                path_order[++path_count] = changed_path
                ranges_by_path[changed_path] = line_range
            }
        }
        END {
            for (path_index = 1; path_index <= path_count; path_index++)
                printf "- %s: %s\n", path_order[path_index], ranges_by_path[path_order[path_index]]
        }'
echo
echo "## Build"
echo
# Whether there was a build since HEAD last moved (checkout, pull, commit):
# clang-tidy reads compile_commands.json, which misses new files and points
# at stale generated headers until the next build. HEAD's reflog is written
# at every such move, so its mtime is when the checkout last changed.
head_log=$(git rev-parse --path-format=absolute --git-path logs/HEAD)
# Up to four levels down: build/, build/<preset>/, and colcon's
# build/<package>/; a link at the root (often into build/) counts too.
mapfile -t compile_databases < <(
    find . -maxdepth 4 -name compile_commands.json -not -path './.git/*' | sort
)
if ((${#compile_databases[@]} == 0)); then
    echo "- No compile_commands.json: not built here, or the build doesn't export it."
    echo "Warning: no build found; build first for clang-tidy" >&2
elif [[ ! -f $head_log ]]; then
    echo "- Compilation databases: ${compile_databases[*]}"
    echo "- Built since the last checkout: unknown (no reflog for HEAD)"
else
    stale_databases=()
    for compile_database in "${compile_databases[@]}"; do
        build_directory=$(dirname "$(realpath "$compile_database")")
        if [[ $build_directory == "$repository_root" ]]; then
            # A database at the root, not in a build directory: the rest of
            # the root holds sources, so only the file's own time tells.
            [[ $compile_database -nt $head_log ]] || stale_databases+=("$compile_database")
        elif [[ -z $(find "$build_directory" -newer "$head_log" -print -quit) ]]; then
            # Nothing in the build directory was written after HEAD moved.
            stale_databases+=("$compile_database")
        fi
    done
    echo "- Compilation databases: ${compile_databases[*]}"
    if ((${#stale_databases[@]} == 0)); then
        echo "- Built since the last checkout: yes"
    else
        echo "- Not built since the last checkout: ${stale_databases[*]}"
        echo "Warning: ${#stale_databases[@]} build(s) older than the checkout; build first for clang-tidy" >&2
    fi
fi
echo
echo "## Skip candidates"
echo
echo "Lock files, vendored, generated and binary files, by name; check before"
echo "skipping, and say in the notes what was skipped."
echo
# By name only: a quick first cut, the agent decides. Binary files show as
# "-" in numstat.
"${plain_diff[@]}" --numstat "$merge_base" HEAD |
    awk -F '\t' '
        $1 == "-" { print "- " $3 " (binary)"; next }
        $3 ~ /(^|\/)(package-lock\.json|pnpm-lock\.yaml|yarn\.lock|Cargo\.lock|flake\.lock|poetry\.lock|uv\.lock|go\.sum|conan\.lock)$/ {
            print "- " $3 " (lock file)"; next
        }
        $3 ~ /(^|\/)(vendor|third_party|3rdparty|external|thirdparty)\// { print "- " $3 " (vendored)"; next }
        $3 ~ /(\.pb\.(h|cc|go)|_pb2\.py|_generated\.[a-z]+|\.min\.(js|css)|\.snap)$/ {
            print "- " $3 " (generated)"; next
        }'
