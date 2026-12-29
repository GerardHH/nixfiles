"""Leaving a box after a shell: the last one out stops it.

By the launcher itself, or by its exit watch (exit_watch.py) when the launcher
ended while the shell ran.
"""

import time
from typing import NamedTuple

import podman
from checkout import Checkout
from console import log
from git_checks import warn_about_checkout

# In argv[0] of every devjail shell in a box, so the last one out can tell
# whether others are still in.
SHELL_MARKER = "devjail-shell"

LISTING_ROUNDS = 20
SECONDS_BETWEEN_ROUNDS = 0.2
# Some 2 s after the SIGHUP, which goes out in the first round.
KILL_ROUND = 11


class BoxShells(NamedTuple):
    """The devjail shells in a box: this launcher's own, and the others."""

    own_shell: podman.BoxProcess | None
    others_count: int


def leave_box(checkout: Checkout, own_shell_name: str) -> None:
    """Stops the box when no other devjail shell is in it.

    Else it ends this launcher's own shell, should that still run: after a
    closed pane it does, as conmon holds its terminal in the box, and it would
    keep the box up for good. It gets a SIGHUP, as from a closed terminal,
    then a SIGKILL.

    The shells are counted again after each signal, so a shell that left
    meanwhile in another pane, whose launcher still saw this one, doesn't
    leave the box up with nobody in it.
    """
    box_name = checkout.box_name
    for listing_round in range(1, LISTING_ROUNDS + 1):
        shells = _list_shells(box_name, own_shell_name)
        if shells is None:
            _leave_unlisted_box(checkout)
            return
        if shells.others_count == 0:
            log.info("last shell out; stopping %s", box_name)
            podman.stop_box(box_name, grace_seconds=2)
            warn_about_checkout(checkout)
            return
        if shells.own_shell is None:
            return
        if listing_round == 1:
            _signal_shell(box_name, shells.own_shell, "HUP")
        elif listing_round == KILL_ROUND:
            _signal_shell(box_name, shells.own_shell, "KILL")
        time.sleep(SECONDS_BETWEEN_ROUNDS)
    log.info(
        "the shell this launcher left in %s doesn't end, so the box stays up", box_name
    )


def _leave_unlisted_box(checkout: Checkout) -> None:
    """Leaves a box podman can't list: gone already, or left running.

    Never a stop on a guess: it may still have shells in it.
    """
    if podman.box_is_running(checkout.box_name):
        log.info("can't list the shells in %s; leaving it running", checkout.box_name)
    else:
        warn_about_checkout(checkout)


def _list_shells(box_name: str, own_shell_name: str) -> BoxShells | None:
    """The box's devjail shells, or None when podman can't list them.

    A subshell bash forks shows its parent's argv[0], so of two with this
    launcher's name the one that leads its process group is the shell.
    """
    box_processes = podman.list_box_processes(box_name)
    if box_processes is None:
        return None
    own_shell = None
    others_count = 0
    for process in box_processes:
        if not process.name.startswith(SHELL_MARKER):
            continue
        if process.name != own_shell_name:
            others_count += 1
        elif own_shell is None or process.process_id == process.process_group:
            own_shell = process
    return BoxShells(own_shell, others_count)


def _signal_shell(
    box_name: str, own_shell: podman.BoxProcess, signal_name: str
) -> None:
    """Signals a shell in the box, and its process group when it leads one.

    With a terminal it does: a command after -- runs in that group, and an
    interactive bash passes a SIGHUP on to its jobs. kill is bash's own, so the
    box needs nothing more.
    """
    signal_target = own_shell.process_id
    if own_shell.process_id == own_shell.process_group:
        signal_target = f"-{own_shell.process_id}"
    podman.run_in_box(box_name, 'kill -s "$1" -- "$2"', signal_name, signal_target)
