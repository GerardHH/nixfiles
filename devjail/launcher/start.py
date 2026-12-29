"""Starting the project's box, or joining it, after the checks before that."""

import os

import checkouts_list
import git_checks
import new_box
import paths
import podman
import processes
from checkout import Checkout, find_checkout
from console import log
from errors import DevjailError
from settings import Settings, read_settings
from shell import open_shell


def enter_box(requested_command: list[str]) -> int:
    """Opens a shell in the project's box, or runs the command there.

    Starts the box when it isn't up yet. The checks come first either way.
    Returns the shell's status, or the command's.
    """
    processes.require_program("podman", "devjail uses the host's own")
    processes.require_program(
        "nix", "devjail builds the box's /nix image with the host's own"
    )
    settings = read_settings()
    checkout = _find_project()
    _refuse_listed_paths(checkout, settings)
    git_checks.prepare_git_directory(checkout)
    git_checks.warn_about_checkout(checkout)
    checkouts_list.add(checkout)
    if podman.box_is_running(checkout.box_name):
        log.info("joining %s", checkout.box_name)
    else:
        new_box.start_box(checkout, settings)
    return open_shell(checkout, requested_command)


def _find_project() -> Checkout:
    """The checkout around the current directory, if a box can have it."""
    checkout = find_checkout()
    if checkout is None:
        raise DevjailError("not in a git checkout; devjail runs a box per checkout")
    if "\n" in checkout.root:
        raise DevjailError(
            "the checkout's path has a newline in it, which devjail can't list"
        )
    if checkout.root in ("/", os.path.realpath(paths.home_folder())):
        raise DevjailError(
            f"won't mount {checkout.root} into a box: run it in a project's checkout"
        )
    return checkout


def _refuse_listed_paths(checkout: Checkout, settings: Settings) -> None:
    """Refuses a checkout at or below one of the settings' refusePaths.

    Both by their real paths. A listed path that doesn't exist (yet) counts
    as it's written.
    """
    for refuse_path in settings.refuse_paths:
        refused_folder = os.path.realpath(paths.expand_home(refuse_path))
        if paths.is_within(checkout.root, refused_folder):
            raise DevjailError(
                f"{checkout.root} is under {refused_folder}, which "
                f"{settings.settings_file} refuses (refusePaths)"
            )
