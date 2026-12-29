"""devjail push: pushes the checkout's branch from the host, with its keys.

git runs on the host here, in a checkout whose .git the box writes. So nothing
the box can fake decides what's shown or pushed ("Credentials" in
devjail/README.md): push_checks.py refuses what would mislead git, host_git.py
runs git without the box's hooks and settings, push_plan.py asks the remote
itself, and push_views.py shows commit text without escape codes.
"""

import sys

from checkout import resolve_checkout
from console import log
from errors import DevjailError
from host_git import HostGit
from push_checks import refuse_git_lfs, refuse_misleading_files
from push_plan import PushPlan, make_push_plan
from push_views import SHORT_HASH, page_new_commits, page_range_diff, show_summary


def push_checkout(given_folder: str, remote_name: str) -> None:
    """Fetches, shows what would be pushed, asks, and pushes."""
    checkout = resolve_checkout(given_folder)
    git = HostGit(checkout)
    refuse_misleading_files(checkout)
    plan = make_push_plan(git, checkout, remote_name)
    if plan.remote_commit == plan.branch.commit:
        log.info(
            "fetched; %s is the same on %s, nothing to push",
            plan.branch.name,
            plan.remote.name,
        )
        return
    refuse_git_lfs(git, plan.branch.commit, plan.branch.name)
    show_summary(git, plan)
    if not _ask_to_push(git, plan):
        log.info("nothing pushed")
        return
    _push(git, plan)


def wait_for_enter() -> None:
    """Keeps the popup open until Enter, so its last words stay readable."""
    print("Enter closes this popup ", end="", file=sys.stderr)
    sys.stdin.readline()


def _ask_to_push(git: HostGit, plan: PushPlan) -> bool:
    """Asks until the answer is a push or none, showing the views asked for.

    p pushes what adds to the remote's branch, P also what overwrites it, so a
    rewrite is never pushed by the key an ordinary push takes. P on a
    fast-forward pushes it as p would: nothing gets overwritten.
    """
    question = (
        f"Push {plan.commit_count} commit(s) to {plan.target}? "
        "[p]ush, [d]iff, [s]tat, [n]o: "
    )
    if plan.needs_force:
        question = (
            f"Force-push {plan.commit_count} commit(s) to {plan.target}? "
            "[P] force push, [d]iff, [s]tat, [r]ange-diff, [n]o: "
        )
    while True:
        match _read_answer(question):
            case "P":
                return True
            case "p" if not plan.needs_force:
                return True
            case "p":
                log.info(
                    "%s has commits %s lacks (listed above), so p doesn't push it: "
                    "that needs a force push, which is P",
                    plan.target,
                    plan.branch.name,
                )
            case "d" | "D":
                page_new_commits(git, plan, with_patch=True)
            case "s" | "S":
                page_new_commits(git, plan, with_patch=False)
            case "r" | "R" if plan.needs_force:
                page_range_diff(git, plan)
            case "r" | "R":
                log.info(
                    "nothing was rewritten, so there's no range-diff: d shows the "
                    "commits"
                )
            case _:
                return False


def _read_answer(question: str) -> str:
    """The answer to a question, n when there's none to read.

    A line without its end isn't an answer: the input stopped halfway.
    """
    print(f"\n{question}", end="")
    answer_line = sys.stdin.readline()
    return answer_line.strip() if answer_line.endswith("\n") else "n"


def _push(git: HostGit, plan: PushPlan) -> None:
    """Pushes the commit shown, by its hash, to the branch's full name.

    With a lease on the remote's state shown (empty: the branch must not exist
    yet), so a remote that moved meanwhile refuses, instead of getting
    something the summary didn't show. A lease with the expected commit lets
    git overwrite the branch, so a fast-forward, a new branch and a rewrite on
    P are the same push: which one it is was settled by the answer.
    """
    has_pushed = git.run(
        *("push", "--no-verify", "--no-recurse-submodules"),
        f"--force-with-lease={plan.branch.ref}:{plan.remote_commit}",
        *(plan.remote.name, f"{plan.branch.commit}:{plan.branch.ref}"),
    )
    if not has_pushed:
        raise DevjailError(f"pushing to {plan.remote.name} failed")
    if plan.needs_force:
        log.info(
            "force-pushed %d commit(s) to %s, over %s",
            plan.commit_count,
            plan.target,
            plan.remote_commit[:SHORT_HASH],
        )
    else:
        log.info("pushed %d commit(s) to %s", plan.commit_count, plan.target)
