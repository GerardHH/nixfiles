"""What keeps the box from making the host's git run something.

"git in a shared checkout" in devjail/README.md. Checked at every start and
join, as the host's git may have changed things in between.
"""

import os
import re
from collections.abc import Iterator
from itertools import islice

import paths
import processes
from checkout import Checkout, has_own_git_directory, is_immutable
from console import indent_lines, log
from errors import DevjailError

# How many finds a warning lists.
REPORTED_COUNT = 5


def prepare_git_directory(checkout: Checkout) -> None:
    """Refuses a .git the box could turn against the host, and readies the
    mount points for the parts of it the box may only read."""
    _refuse_foreign_git_directory(checkout)
    _refuse_unlocked_config(checkout)
    _refuse_hooks_in_project(checkout)
    _make_mount_folders(checkout)
    _prepare_commondir(checkout)


def _refuse_foreign_git_directory(checkout: Checkout) -> None:
    """Refuses a worktree or a submodule, whose .git points elsewhere."""
    if not has_own_git_directory(checkout):
        raise DevjailError(
            f"{checkout.git_directory} isn't a folder (a worktree or submodule?): "
            "devjail needs a checkout's own .git"
        )


def _refuse_unlocked_config(checkout: Checkout) -> None:
    """Refuses a .git/config without the immutable flag.

    The flag rather than a read-only mount, which doesn't hold on this file:
    git on the host replaces it at every write, and that detaches the mount.
    """
    if not is_immutable(checkout.git_config):
        raise DevjailError(
            f"{checkout.git_config} isn't immutable, so the box could set what the "
            "host's git runs.\n"
            "Set the flag once (host commands that write the config then fail until "
            "devjail unlock):\n"
            f"  devjail lock {checkout.root}"
        )


def _make_mount_folders(checkout: Checkout) -> None:
    """Makes .git/hooks and .git/info, for the read-only mounts to land on.

    info/ holds exclude, which could hide a planted file from git status, and
    attributes and grafts, which change what a diff or the log shows.
    """
    for folder_name in ("hooks", "info"):
        os.makedirs(f"{checkout.git_directory}/{folder_name}", exist_ok=True)


def _refuse_hooks_in_project(checkout: Checkout) -> None:
    """Refuses a core.hooksPath in the project, where the box could write hooks.

    Reading it is safe: git config runs nothing from the config it reads.
    """
    hooks_path = processes.read_output(
        "git", "-C", checkout.root, "config", "--get", "core.hooksPath"
    )
    if not hooks_path:
        return
    # A relative path is from the checkout's root; join leaves others alone.
    real_hooks_path = os.path.realpath(
        os.path.join(checkout.root, paths.expand_home(hooks_path))
    )
    if paths.is_within(real_hooks_path, checkout.root):
        raise DevjailError(
            f"core.hooksPath points into the project ({real_hooks_path}), where the "
            "box could write hooks"
        )


def _prepare_commondir(checkout: Checkout) -> None:
    """Writes .git/commondir, or refuses one that points git elsewhere.

    It's mounted read-only, and a mount needs a file to land on. One that
    holds "." changes nothing for git on the host (tested 2026-12-18).
    """
    commondir_file = f"{checkout.git_directory}/commondir"
    if not os.path.exists(commondir_file):
        with open(commondir_file, "wb") as opened_file:
            opened_file.write(b".\n")
        return
    with open(commondir_file, "rb") as opened_file:
        common_directory = os.fsdecode(opened_file.read()).rstrip("\n")
    if common_directory != ".":
        raise DevjailError(
            f"{commondir_file} points git at {common_directory}, not the checkout's "
            "own .git"
        )


def warn_about_checkout(checkout: Checkout) -> None:
    """Warns about what a box may have left in the checkout for the host.

    At a start, at a join and when the last shell leaves, as the box can plant
    it at any time. Warned about, not refused: the user may have done either.
    """
    planted_repositories = _find_repositories(checkout)
    if planted_repositories:
        log.warning(
            "repositories further down, whose config the host's git runs there:\n%s",
            indent_lines(planted_repositories),
        )
    hidden_entries = _find_hidden_entries(checkout)
    if hidden_entries:
        log.warning(
            "files whose changes git status and git diff leave out (skip-worktree S, "
            "assume-unchanged lowercase):\n%s\n"
            "  list them all with: git ls-files -v | grep '^[a-zS] '",
            indent_lines(hidden_entries),
        )


def _find_repositories(checkout: Checkout) -> list[str]:
    """The first repositories in the checkout other than its own."""
    return list(islice(_walk_repositories(checkout), REPORTED_COUNT))


def _walk_repositories(checkout: Checkout) -> Iterator[str]:
    """Repositories whose config the host's git runs when it works there.

    A .git (folder or file) other than the checkout's own, or a bare layout
    (HEAD beside objects/ and refs/), which git finds without a .git.
    host-shell.bash keeps a host shell's git from finding either.

    The scan goes into no .git, the checkout's own or another: os.walk goes on
    with what's left in subfolder_names.
    """
    for folder, subfolder_names, file_names in os.walk(checkout.root):
        if folder != checkout.root and ".git" in (*subfolder_names, *file_names):
            yield f"{folder}/.git"
        if ".git" in subfolder_names:
            subfolder_names.remove(".git")
        if _is_bare_layout(folder, subfolder_names, file_names):
            yield folder


def _is_bare_layout(
    folder: str, subfolder_names: list[str], file_names: list[str]
) -> bool:
    """Whether git would take the folder itself for a repository.

    A HEAD that's a symlink is left out, as launcher.sh does, though git takes
    one: to fix after the port (part 4 of step 4.8 in docs/devjail.md).
    """
    return (
        "HEAD" in file_names
        and not os.path.islink(f"{folder}/HEAD")
        and {"objects", "refs"}.issubset(subfolder_names)
    )


def _find_hidden_entries(checkout: Checkout) -> list[str]:
    """The first index entries marked skip-worktree or assume-unchanged.

    git status and git diff leave their changes out, so a review misses
    them, and a switch of nixfiles builds them all the same. The marks live in
    the index, which the box writes when it stages. git ls-files on the host
    runs nothing, as the checkout's config is immutable.
    """
    index_entries = processes.read_lines("git", "-C", checkout.root, "ls-files", "-v")
    hidden_entries = (entry for entry in index_entries if re.match("[a-zS] ", entry))
    return list(islice(hidden_entries, REPORTED_COUNT))
