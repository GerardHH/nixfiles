"""The mark on the host's tmux pane that a box runs in."""

import contextlib
import os
import shutil
from collections.abc import Generator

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
