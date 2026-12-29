"""A project's checkout: finding it, its box's name, and its lock."""

import hashlib
import os
import re
from typing import NamedTuple

import processes
from errors import DevjailError


class Checkout(NamedTuple):
    """A checkout by its real path, and the names that follow from it."""

    root: str

    @property
    def git_directory(self) -> str:
        return f"{self.root}/.git"

    @property
    def git_config(self) -> str:
        return f"{self.git_directory}/config"

    @property
    def box_name(self) -> str:
        """The box's name, fixed by the path.

        So a second pane finds the same box, and remove the same volume. The
        folder's name to read, a hash of the full path to tell apart two
        checkouts of the same name.

        On the path's bytes, so an é becomes two dashes: existing home
        volumes have these names (launcher.sh made them with tr), and by
        another name a project would lose its volume.
        """
        folder_name = os.fsencode(self.root.rpartition("/")[2])
        readable_name = re.sub(rb"[^a-zA-Z0-9_.-]", b"-", folder_name).decode("ascii")
        path_hash = hashlib.sha256(os.fsencode(self.root)).hexdigest()[:8]
        return f"devjail-{readable_name}-{path_hash}"

    @property
    def home_volume(self) -> str:
        return f"{self.box_name}-home"


def find_checkout() -> Checkout | None:
    """The checkout around the current directory, or None outside one.

    By its real path, so a symlink can't hide a refused folder behind another
    name ("Project settings" in devjail/README.md). safe.bareRepository: a
    bare repository a box planted doesn't make its folder the project.
    """
    checkout_root = processes.read_output(
        "git", "-c", "safe.bareRepository=explicit", "rev-parse", "--show-toplevel"
    )
    return Checkout(os.path.realpath(checkout_root)) if checkout_root else None


def has_own_git_directory(checkout: Checkout) -> bool:
    """Whether .git is a folder in the checkout: no worktree or submodule."""
    return os.path.isdir(checkout.git_directory) and not os.path.islink(
        checkout.git_directory
    )


def resolve_checkout(given_folder: str) -> Checkout:
    """The checkout a subcommand works on: the folder given, else the one
    around the current directory."""
    if given_folder:
        if not os.path.exists(given_folder):
            raise DevjailError(f"no such folder: {given_folder}")
        checkout = Checkout(os.path.realpath(given_folder))
    else:
        found_checkout = find_checkout()
        if found_checkout is None:
            raise DevjailError("not in a git checkout; name the checkout's folder")
        checkout = found_checkout
    if not has_own_git_directory(checkout):
        raise DevjailError(
            f"{checkout.git_directory} isn't a folder: not a checkout devjail could "
            "have used"
        )
    return checkout


def is_immutable(file_path: str) -> bool:
    """Whether the file has the immutable flag. lsattr needs no root."""
    attributes_line = processes.read_output("lsattr", file_path)
    if attributes_line is None:
        raise DevjailError(f"can't read the attributes of {file_path} (lsattr)")
    # "----i---------e------- /the/path"
    return "i" in attributes_line.partition(" ")[0]
