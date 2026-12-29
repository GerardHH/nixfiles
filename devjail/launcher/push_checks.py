"""What devjail push refuses in the checkout, before git works in it.

Things in .git, which the box can write, that would have the host's git write
or read outside the checkout, or hide something from what's shown.
"""

import contextlib
import os

from checkout import Checkout
from console import indent_lines, replace_control_characters
from errors import DevjailError
from host_git import HostGit

# How many entries of an alternates file are shown.
SHOWN_ENTRIES = 10


def refuse_misleading_files(checkout: Checkout) -> None:
    """Refuses symlinks, alternates and a shallow file in .git."""
    _refuse_symlinks(checkout)
    _refuse_alternates(checkout)
    _refuse_shallow_checkout(checkout)


def refuse_git_lfs(git: HostGit, commit: str, branch_name: str) -> None:
    """Refuses a branch with Git LFS, which devjail push doesn't handle yet.

    Its pre-push hook is off here, and .lfsconfig, which says where the
    objects go, is the box's file.
    """
    attributes_files = ":(glob)**/.gitattributes"
    if git.succeeds(
        *("grep", "--quiet", "--fixed-strings", "filter=lfs"),
        *(commit, "--", attributes_files),
    ):
        raise DevjailError(
            f"{branch_name} uses Git LFS, which devjail push doesn't handle yet"
        )


def _refuse_symlinks(checkout: Checkout) -> None:
    """Refuses a symlink anywhere in .git.

    The host's git would write refs, reflogs or packs through it, outside the
    checkout. git never makes one itself.
    """
    planted_link = _find_symlink(checkout.git_directory)
    if planted_link is not None:
        raise DevjailError(
            f"{replace_control_characters(planted_link)} is a symlink; git on the host "
            "would write through it. Look at it, remove it, then push again"
        )


def _find_symlink(folder: str) -> str | None:
    """A symlink in the folder or anywhere below it, if there is one.

    With os.scandir: os.walk skips a folder it can't read without a word,
    where this ends the push. A list of folders to go, as the box could nest
    them deeper than Python lets a function call itself.
    """
    folders_to_search = [folder]
    while folders_to_search:
        # A file or folder may go while the box works in .git.
        with (
            contextlib.suppress(FileNotFoundError),
            os.scandir(folders_to_search.pop()) as entries,
        ):
            for entry in entries:
                if entry.is_symlink():
                    return entry.path
                if entry.is_dir(follow_symlinks=False):
                    folders_to_search.append(entry.path)
    return None


def _refuse_alternates(checkout: Checkout) -> None:
    """Refuses objects/info/alternates with entries, and shows them.

    A push could send objects of another repository on the host through it. A
    file without entries passes: git skips empty lines and lines that start
    with #, and Claude Code's sandbox leaves an empty one behind as a mount
    point (with .claude-sandbox-noreplace folders beside it; seen 2026-12-21).
    """
    alternates_file = f"{checkout.git_directory}/objects/info/alternates"
    if not os.path.lexists(alternates_file):
        return
    if not os.path.isfile(alternates_file):
        raise DevjailError(
            f"{alternates_file} isn't a file. Look at it, remove it, then push again"
        )
    with open(alternates_file, "rb") as opened_file:
        alternates_lines = os.fsdecode(opened_file.read()).split("\n")
    entries = [line for line in alternates_lines if line and not line.startswith("#")]
    if entries:
        shown_entries = map(replace_control_characters, entries[:SHOWN_ENTRIES])
        raise DevjailError(
            f"{alternates_file} points git at objects outside the checkout:\n"
            f"{indent_lines(shown_entries, indent='    ')}\n"
            "devjail push won't push with alternates. Remove the file "
            f"(rm {alternates_file}), then push again"
        )


def _refuse_shallow_checkout(checkout: Checkout) -> None:
    """Refuses a shallow file, which hides history from what's shown."""
    shallow_file = f"{checkout.git_directory}/shallow"
    if os.path.lexists(shallow_file):
        raise DevjailError(
            f"{shallow_file} exists: devjail push doesn't handle shallow checkouts"
        )
