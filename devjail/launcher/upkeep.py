"""devjail lock, unlock and remove: a checkout's flag, and its end."""

import os
import subprocess
import sys

import checkouts_list
import paths
import podman
import processes
from checkout import Checkout, is_immutable, resolve_checkout
from console import indent_lines, log
from errors import DevjailError

# How many lines of what would be lost are shown.
SHOWN_COUNT = 10


def lock_checkout(given_folder: str) -> None:
    """Makes .git/config immutable, which a box needs before it starts."""
    checkout = resolve_checkout(given_folder)
    git_config = checkout.git_config
    if not os.path.isfile(git_config) or os.path.islink(git_config):
        raise DevjailError(f"{git_config} isn't a file")
    if is_immutable(git_config):
        log.info("%s is immutable already", git_config)
        return
    log.info("making %s immutable (sudo chattr +i)", git_config)
    _change_flag_as_root("+i", git_config)
    if not is_immutable(git_config):
        raise DevjailError(f"chattr ran, but {git_config} isn't immutable")
    log.info(
        "locked; host commands that write this config now fail until devjail unlock"
    )


def unlock_checkout(given_folder: str) -> None:
    """Takes the flag off again, unless a box could then write the config."""
    checkout = resolve_checkout(given_folder)
    git_config = checkout.git_config
    if not is_immutable(git_config):
        log.info("%s isn't immutable; nothing to unlock", git_config)
        return
    processes.require_program("podman", "devjail needs it to see that no box runs")
    if podman.box_is_running(checkout.box_name):
        raise DevjailError(
            f"{checkout.box_name} runs: leave its shells first, as the box could "
            "write the config while it's unlocked"
        )
    _take_flag_off(git_config)
    log.info(
        "unlocked; devjail starts no box here until: devjail lock %s", checkout.root
    )


def remove_checkout(given_folder: str, skip_question: bool) -> None:
    """Deletes a checkout with its box's volume, after showing what's lost.

    skip_question skips the question only: every refusal holds with it too.
    The checkout leaves the list last, once the folder and what a box planted
    in it are gone.
    """
    checkout = _find_removable_checkout(given_folder)
    volume_exists = podman.volume_exists(checkout.home_volume)
    _show_what_would_be_lost(checkout, volume_exists)
    if not skip_question and not _confirm("Remove all of that? [y/N] "):
        raise DevjailError("nothing removed")

    if os.path.isfile(checkout.git_config) and is_immutable(checkout.git_config):
        _take_flag_off(checkout.git_config)
    if volume_exists:
        _remove_home_volume(checkout)
    _delete_folder(checkout)
    checkouts_list.remove(checkout)
    log.info("removed %s", checkout.root)


def _find_removable_checkout(given_folder: str) -> Checkout:
    """The checkout in the folder, unless it may not be removed."""
    # argparse lets an empty folder through, e.g. from an unset variable in a
    # script, and resolve_checkout takes that for the current directory.
    if not given_folder:
        raise DevjailError(
            "devjail remove needs the checkout's folder, never the current one by "
            "default"
        )
    checkout = resolve_checkout(given_folder)
    if checkout.root in ("/", os.path.realpath(paths.home_folder())):
        raise DevjailError(f"won't remove {checkout.root}")
    processes.require_program("podman", "devjail needs it to remove the box's volume")
    if podman.box_is_running(checkout.box_name):
        raise DevjailError(f"{checkout.box_name} runs: leave its shells first")
    return checkout


def _show_what_would_be_lost(checkout: Checkout, volume_exists: bool) -> None:
    """Shows uncommitted changes, commits on no remote, and the home volume.

    From git where the checkout still works. git -C at the root finds the
    checkout's own .git, whose config the box couldn't write.
    """
    disk_usage = processes.read_output(
        "du", "--summarize", "--human-readable", checkout.root
    )
    folder_size = (disk_usage or "").partition("\t")[0]
    log.info("about to remove %s (%s)", checkout.root, folder_size)
    uncommitted_changes = processes.read_lines(
        "git", "-C", checkout.root, "status", "--short"
    )
    if uncommitted_changes:
        log.info(
            "  changes not committed (the first %d):\n%s",
            SHOWN_COUNT,
            indent_lines(uncommitted_changes[:SHOWN_COUNT], indent="    "),
        )
    unpushed_commits = processes.read_lines(
        *("git", "-C", checkout.root, "log", "--oneline"),
        *("--max-count", str(SHOWN_COUNT), "--branches", "--not", "--remotes"),
    )
    if unpushed_commits:
        log.info(
            "  commits on no remote (the first %d):\n%s",
            SHOWN_COUNT,
            indent_lines(unpushed_commits, indent="    "),
        )
    if volume_exists:
        log.info(
            "  and the box's home volume %s (agent state, history, caches)",
            checkout.home_volume,
        )


def _confirm(question: str) -> bool:
    """Asks on the terminal itself; without one, the answer is no.

    Not on stdin, so nothing piped into the launcher answers by accident.
    """
    try:
        with open("/dev/tty", "rb") as terminal:
            print(question, end="", file=sys.stderr)
            answer = terminal.readline()
    except OSError:
        return False
    return answer.strip() in (b"y", b"Y")


def _remove_home_volume(checkout: Checkout) -> None:
    if not processes.succeeds("podman", "volume", "rm", checkout.home_volume):
        raise DevjailError(
            f"removing {checkout.home_volume} failed; the checkout is still there"
        )


def _delete_folder(checkout: Checkout) -> None:
    """Deletes the checkout's folder with rm.

    Not with shutil.rmtree, which stops at the first thing it can't delete:
    rm goes on, and names each.
    """
    subprocess.run(["rm", "--recursive", "--force", "--", checkout.root], check=False)
    if os.path.lexists(checkout.root):
        raise DevjailError(f"{checkout.root} is still there, in part")


def _take_flag_off(git_config: str) -> None:
    log.info("taking the immutable flag off %s (sudo chattr -i)", git_config)
    _change_flag_as_root("-i", git_config)


def _change_flag_as_root(flag_change: str, file_path: str) -> None:
    """Runs chattr as root, with sudo's question on the terminal.

    chattr by its path: sudo's secure_path wouldn't find the one on devjail's
    PATH, and the host's may not be there.
    """
    sudo_path = processes.require_program(
        "sudo", "changing the immutable flag needs root"
    )
    chattr_path = processes.require_program("chattr", "it sets the immutable flag")
    chattr_result = subprocess.run(
        [sudo_path, chattr_path, flag_change, file_path], check=False
    )
    if chattr_result.returncode != 0:
        raise DevjailError(f"sudo chattr {flag_change} {file_path} failed")
