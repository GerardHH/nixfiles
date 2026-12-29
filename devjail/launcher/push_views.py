"""What devjail push shows: the summary before its question, and the views.

Commit text is the box's. It's shown without control characters, as escape
codes in a message could hide lines of the summary, and so without git's own
colours.
"""

import contextlib
import re
import subprocess

from console import indent_lines, log, replace_control_characters
from host_git import HostGit
from push_plan import PushPlan, is_default_branch
from signals import wait_through_ctrl_c

# How many commits the summary lists.
LISTED_COMMITS = 20
SHORT_HASH = 12

# Without the box's .mailmap, and without programs that turn a file into text
# or make the diff.
PLAIN_LOG = ("log", "--no-color", "--no-mailmap", "--no-textconv", "--no-ext-diff")
# With each commit's author, as the box commits as whoever it likes.
LIST_FORMAT = "--format=  %h %s%n           %an <%ae>, %ar"
FULL_FORMAT = "--format=commit %H%nAuthor: %an <%ae>%nDate:   %ad%n%n%w(0,4,4)%B"


def show_summary(git: HostGit, plan: PushPlan) -> None:
    """Shows what would be pushed, and what the remote would lose."""
    remote_state = f"at {plan.remote_commit[:SHORT_HASH]}"
    if not plan.remote_commit:
        remote_state = "new branch"
    # Said up front, so a rewrite never reads like an ordinary push.
    if plan.needs_force:
        remote_state += ", rewritten: needs a force push"
    print(
        f"\n  checkout  {plan.checkout.root}\n"
        f"  remote    {plan.remote.name}  {plan.remote.push_url}\n"
        f"  branch    {plan.branch.name} -> {plan.target} ({remote_state})\n"
        f"  pushes    {plan.commit_count} commit(s), ending in "
        f"{plan.branch.commit[:SHORT_HASH]}\n"
    )
    _list_commits(git, plan.new_commits)
    if plan.commit_count > LISTED_COMMITS:
        print(f"  … and {plan.commit_count - LISTED_COMMITS} more: [s] lists them all")
    _warn_about_submodules(git, plan)
    if plan.needs_force:
        _show_lost_commits(git, plan)


def page_new_commits(git: HostGit, plan: PushPlan, *, with_patch: bool) -> None:
    """Shows the new commits in full, with their files or their diffs."""
    patch_option = ["--patch"] if with_patch else []
    _page(
        git.start(*PLAIN_LOG, *patch_option, "--stat", FULL_FORMAT, *plan.new_commits)
    )


def page_range_diff(git: HostGit, plan: PushPlan) -> None:
    """Shows the remote's branch against the local one, commit by commit.

    So an amend or a rebase shows what changed in each commit, not the whole
    diff. The two ranges are spelled out, as remote...local needs a merge
    base, which a rewritten root commit has none of. Notes are off: refs/notes
    is the box's.
    """
    local_commit, remote_commit = plan.branch.commit, plan.remote_commit
    _page(
        git.start(
            *("range-diff", "--no-color", "--no-notes"),
            f"{local_commit}..{remote_commit}",
            f"{remote_commit}..{local_commit}",
        )
    )


def _list_commits(git: HostGit, commit_range: list[str]) -> None:
    """Lists the newest commits of a range, newest first."""
    commit_list = git.require(
        *PLAIN_LOG, "--max-count", str(LISTED_COMMITS), LIST_FORMAT, *commit_range
    )
    if commit_list:
        print(replace_control_characters(commit_list))


def _warn_about_submodules(git: HostGit, plan: PushPlan) -> None:
    """Says which submodules the commits move.

    Submodules aren't pushed from here (their config is the box's to write),
    so a commit that moves one needs that commit on the submodule's remote
    first.
    """
    raw_changes = git.require(
        *("log", "--no-color", "--format=", "--raw", "--no-renames", "-r"),
        *plan.new_commits,
    )
    # ":100644 160000 <hash> <hash> M\t<path>"; 160000 is a submodule's mode.
    moved_submodules = {
        change.partition("\t")[2]
        for change in raw_changes.split("\n")
        if re.match(":(160000 [0-7]*|[0-7]* 160000) ", change)
    }
    if moved_submodules:
        shown_submodules = map(replace_control_characters, sorted(moved_submodules))
        log.info(
            "these commits move submodules; their commits must be on the submodules' "
            "remotes first, as devjail push doesn't push submodules:\n%s",
            indent_lines(shown_submodules, indent="    "),
        )


def _show_lost_commits(git: HostGit, plan: PushPlan) -> None:
    """Lists what a force push takes off the remote's branch.

    After an amend or a rebase, their new versions are among the commits to
    push; the range-diff pairs them up.

    The remote's default branch gets a warning, not a refusal (refused until
    2026-12-22, which blocked amending in a project where main is the only
    branch). A forge's branch protection guards shared ones.
    """
    lost_count = int(git.require("rev-list", "--count", *plan.lost_commits))
    print(
        f"\n  {plan.target} loses {lost_count} commit(s), which {plan.branch.name} "
        "lacks:\n"
    )
    _list_commits(git, plan.lost_commits)
    if lost_count > LISTED_COMMITS:
        print(f"  … and {lost_count - LISTED_COMMITS} more: [r] shows them all")
    if is_default_branch(git, plan):
        print()
        log.info(
            "%s is %s's default branch: whoever pulled it has these commits, and "
            "their next pull won't fast-forward",
            plan.branch.name,
            plan.remote.name,
        )


def _page(git_process: subprocess.Popen[bytes]) -> None:
    """Shows git's output in less, which can start before git is done.

    A Ctrl+C is less's own, which stays open on it. The text has no escape
    codes left, so a -R in the user's LESS changes nothing.
    """
    pager = subprocess.Popen(["less", "--chop-long-lines"], stdin=subprocess.PIPE)

    def feed_pager() -> None:
        assert git_process.stdout and pager.stdin
        # less closes the pipe when it's quit before the end.
        with contextlib.suppress(BrokenPipeError), pager.stdin:
            for output_line in git_process.stdout:
                text_line = output_line.decode(errors="surrogateescape")
                shown_line = replace_control_characters(text_line)
                pager.stdin.write(shown_line.encode(errors="surrogateescape"))

    wait_through_ctrl_c(pager, meanwhile=feed_pager)
    # Quit early, git may still be working on what nobody reads.
    git_process.terminate()
    git_process.wait()
