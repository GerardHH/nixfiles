"""The host's tmux: the mark on a pane that a box runs in, and the push popup."""

import contextlib
import os
import shutil
import subprocess
from collections.abc import Generator

import paths
import processes
from checkout import Checkout

PANE_OPTION = "@devjail_checkout"


@contextlib.contextmanager
def marked_pane(checkout: Checkout) -> Generator[None]:
    """Marks the launcher's pane with the checkout while a shell runs there.

    devjail popup, the host's key for pushing, reads it. Only the host's tmux
    sets it: the box has no way to the tmux server. Unmarked on every way out,
    so a host shell left in the pane doesn't offer a push. Outside tmux it
    does nothing.
    """
    pane_id = os.environ.get("TMUX_PANE")
    if not (os.environ.get("TMUX") and pane_id and shutil.which("tmux")):
        yield
        return
    set_option = ("tmux", "set-option", "-p")
    try:
        processes.succeeds(*set_option, "-t", pane_id, PANE_OPTION, checkout.root)
        yield
    finally:
        processes.succeeds(*set_option, "-u", "-t", pane_id, PANE_OPTION)


def open_push_popup(client_name: str, pane_id: str) -> int:
    """Opens a popup with devjail push for the box in a pane, on a client.

    For the host's tmux binding. The checkout comes from the pane's mark, which
    only the launcher on the host sets. Returns the popup's status.
    """
    processes.require_program("tmux", "the popup is tmux's")
    checkout_root = processes.read_output(
        "tmux", "show-options", "-p", "-q", "-v", "-t", pane_id, PANE_OPTION
    )
    if not checkout_root:
        return _run_tmux(
            "display-message", "-c", client_name, "devjail: no box runs in this pane"
        )
    # The title is a format, in which ## is a #.
    folder_name = os.path.basename(checkout_root).replace("#", "##")
    return _run_tmux(
        *("display-popup", "-c", client_name, "-t", pane_id),
        *("-w", "90%", "-h", "85%", "-T", f" devjail push: {folder_name} "),
        # Closes it when push ends, which waits for Enter first (--wait).
        "-E",
        *(f"{paths.launcher_folder()}/devjail.py", "push", "--wait", checkout_root),
    )


def _run_tmux(*arguments: str) -> int:
    return subprocess.run(["tmux", *arguments], check=False).returncode
