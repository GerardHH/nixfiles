"""What devjail push would push, and where: the branch, the remote, its state.

Taken once, and only from what the box can't fake: .git/config, which it can't
write, and the remote itself, not refs/remotes.
"""

import re
from typing import NamedTuple

from checkout import Checkout
from console import log, replace_control_characters
from errors import DevjailError
from host_git import HostGit


class Branch(NamedTuple):
    """The branch the box has checked out, and its commit.

    The commit is taken once: what's shown is what's pushed, even if the box
    commits on meanwhile.
    """

    name: str
    commit: str

    @property
    def ref(self) -> str:
        return f"refs/heads/{self.name}"


class Remote(NamedTuple):
    name: str
    push_url: str


class PushPlan(NamedTuple):
    """The push that's shown, asked about and then done."""

    checkout: Checkout
    branch: Branch
    remote: Remote
    # The remote's branch as the remote itself has it; empty when it has none.
    remote_commit: str
    # The remote's branches, as far as the commits are here: what's on none of
    # them is new to the remote.
    known_remote_commits: list[str]
    commit_count: int
    # The remote's branch has commits the local one lacks: an amend or a rebase
    # in the box rewrote it, or someone else pushed to it. Pushing overwrites
    # those.
    needs_force: bool

    @property
    def target(self) -> str:
        """The remote's branch, as it's shown."""
        return f"{self.remote.name}/{self.branch.name}"

    @property
    def new_commits(self) -> list[str]:
        """git's arguments for the commits the remote lacks."""
        return [self.branch.commit, "--not", *self.known_remote_commits]

    @property
    def lost_commits(self) -> list[str]:
        """git's arguments for the commits a force push takes off the remote."""
        return [self.remote_commit, "--not", self.branch.commit]


def make_push_plan(git: HostGit, checkout: Checkout, remote_name: str) -> PushPlan:
    """Fetches, and works out the push. An empty remote name is the default.

    Fetched first, so the box sees the remote's branches to rebase onto, and
    the host has the objects to compare with.
    """
    branch = _read_branch(git)
    remote = _find_remote(git, checkout, remote_name)
    log.info("fetching %s (%s)", remote.name, remote.push_url)
    if not git.run(
        *("fetch", "--no-recurse-submodules", "--no-write-fetch-head", "--quiet"),
        remote.name,
    ):
        raise DevjailError(f"fetching {remote.name} failed")
    remote_commits = _list_remote_branches(git, remote)
    remote_commit = remote_commits.get(branch.ref, "")
    known_remote_commits = [
        commit
        for commit in remote_commits.values()
        if git.succeeds("cat-file", "-e", f"{commit}^{{commit}}")
    ]
    if remote_commit and remote_commit not in known_remote_commits:
        raise DevjailError(
            f"{remote.name}'s {branch.name} moved while fetching; push again"
        )
    commit_count = git.require(
        "rev-list", "--count", branch.commit, "--not", *known_remote_commits
    )
    return PushPlan(
        checkout=checkout,
        branch=branch,
        remote=remote,
        remote_commit=remote_commit,
        known_remote_commits=known_remote_commits,
        commit_count=int(commit_count),
        needs_force=bool(remote_commit)
        and not git.succeeds(
            "merge-base", "--is-ancestor", remote_commit, branch.commit
        ),
    )


def is_default_branch(git: HostGit, plan: PushPlan) -> bool:
    """Whether the branch is the remote's default one.

    By the remote's own HEAD, not refs/remotes/<remote>/HEAD, which is the
    box's. Without an answer, or a HEAD, it isn't: that only costs a warning,
    and the push itself shows a remote that's down.
    """
    head_listing = git.read("ls-remote", "--symref", plan.remote.name, "HEAD")
    default_branch = re.search(
        r"^ref: (refs/heads/\S+)\s+HEAD$", head_listing or "", re.M
    )
    return default_branch is not None and default_branch[1] == plan.branch.ref


def _read_branch(git: HostGit) -> Branch:
    branch_ref = git.read("symbolic-ref", "--quiet", "HEAD")
    if branch_ref is None:
        raise DevjailError(
            "HEAD is detached: check out a branch in the box, then push again"
        )
    branch_name = branch_ref.removeprefix("refs/heads/")
    if branch_name == branch_ref or not git.succeeds(
        "check-ref-format", "--branch", branch_name
    ):
        raise DevjailError(
            f"HEAD points at {replace_control_characters(branch_ref)}, not a branch"
        )
    commit = git.read("rev-parse", "--verify", "--quiet", f"{branch_ref}^{{commit}}")
    if commit is None:
        raise DevjailError(f"{branch_name} has no commits yet")
    return Branch(branch_name, commit)


def _find_remote(git: HostGit, checkout: Checkout, remote_name: str) -> Remote:
    """The remote by its name, else origin or the only one.

    From .git/config only: one git would otherwise take from the legacy
    .git/remotes or .git/branches is the box's.
    """
    url_keys = git.read(
        *("config", "--local", "--name-only"),
        *("--get-regexp", r"^remote\..*\.url$"),
    )
    # dict.fromkeys: a remote may have more than one URL.
    configured_remotes = list(
        dict.fromkeys(
            url_key.removeprefix("remote.").removesuffix(".url")
            for url_key in (url_keys or "").split("\n")
            if url_key
        )
    )
    remote_name = remote_name or _pick_default_remote(configured_remotes, checkout)
    if remote_name not in configured_remotes:
        raise DevjailError(f"no remote {remote_name} in {checkout.git_config}")
    return Remote(remote_name, git.require("remote", "get-url", "--push", remote_name))


def _pick_default_remote(configured_remotes: list[str], checkout: Checkout) -> str:
    if "origin" in configured_remotes:
        return "origin"
    if not configured_remotes:
        raise DevjailError(
            f"{checkout.git_config} has no remote; add one on the host (devjail "
            "unlock, git remote add, devjail lock)"
        )
    if len(configured_remotes) > 1:
        raise DevjailError(
            f"several remotes and no origin ({' '.join(configured_remotes)}): name "
            "one with --remote"
        )
    return configured_remotes[0]


def _list_remote_branches(git: HostGit, remote: Remote) -> dict[str, str]:
    """The remote's branches by their full names, from the remote itself.

    The box can rewrite refs/remotes at any time.
    """
    branch_listing = git.read(
        "ls-remote", remote.name, "refs/heads/*", show_errors=True
    )
    if branch_listing is None:
        raise DevjailError(f"listing the branches of {remote.name} failed")
    # "<commit>\t<ref>" a line.
    branch_lines = (line.partition("\t") for line in branch_listing.split("\n") if line)
    return {ref: commit for commit, _, ref in branch_lines}
