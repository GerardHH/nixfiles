"""The exit watch: leaves the box for a launcher that ended during a shell.

A closed tmux pane hangs up the launcher, and a moment later the host's bash
in the pane passes the SIGHUP on to the launcher's whole process group. A
SIGKILL ends it without any warning. Either way nobody would stop the box, so
that isn't left to the launcher's own way out.

A second process, forked from the launcher, holds the read end of a pipe whose
write end only the launcher has. The pipe closes when the launcher ends,
however it ends. If the launcher said DONE first, it left the box itself.
Otherwise the watch does.

It has a session of its own, which the pane's signals don't reach.
"""

import contextlib
import os
import signal
from collections.abc import Callable
from datetime import datetime

import paths
import signals
from console import log

DONE = b"done"


class ExitWatch:
    """The launcher's end of the pipe, while a shell runs."""

    def __init__(self, write_end: int) -> None:
        self._write_end = write_end

    def finish(self) -> None:
        """Lets the watch go, once the launcher has left the box itself."""
        # OSError: a watch that's gone, which has nothing left to do either.
        with contextlib.suppress(OSError):
            os.write(self._write_end, DONE)
        os.close(self._write_end)


def start_exit_watch(box_name: str, leave_box: Callable[[], None]) -> ExitWatch:
    """Starts the watch, right before the shell.

    The programs the launcher runs don't get the pipe (Python's are closed in
    them), so a podman that lingers after the launcher can't keep the watch
    waiting.
    """
    log_path = f"{paths.state_folder()}/exit-watch.log"
    os.makedirs(paths.state_folder(), exist_ok=True)
    read_end, write_end = os.pipe()
    # Held back during the fork, so a signal can't raise in the watch before
    # that ignores them.
    signal.pthread_sigmask(signal.SIG_BLOCK, signals.ENDING_SIGNALS)
    if os.fork() == 0:
        # _exit, so the watch never goes on as a second launcher.
        try:
            os.close(write_end)
            _watch_launcher(read_end, log_path, box_name, leave_box)
        finally:
            os._exit(0)
    signal.pthread_sigmask(signal.SIG_UNBLOCK, signals.ENDING_SIGNALS)
    os.close(read_end)
    return ExitWatch(write_end)


def _watch_launcher(
    read_end: int, log_path: str, box_name: str, leave_box: Callable[[], None]
) -> None:
    """Waits for the launcher's end, and leaves the box if it didn't."""
    _leave_the_pane()
    with open(read_end, "rb") as launcher_pipe:
        if launcher_pipe.read() == DONE:
            return
    log_descriptor = os.open(log_path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o666)
    _point_output_at(log_descriptor)
    _write_line(box_name, "the launcher ended during a shell; leaving the box for it")
    try:
        leave_box()
    except Exception:
        # Nobody is left to see it but the log's reader.
        log.exception("leaving %s failed", box_name)
    _write_line(box_name, "watch done")


def _leave_the_pane() -> None:
    """Cuts the watch loose from the launcher's terminal and its signals.

    Without its output there, nothing keeps the pane open, or a script that
    reads the launcher's output waiting. The signals are ignored as well, in
    the programs it runs too, against one meant for the launcher by name.
    """
    signals.ignore_signals()
    signal.pthread_sigmask(signal.SIG_UNBLOCK, signals.ENDING_SIGNALS)
    os.setsid()
    null_descriptor = os.open(os.devnull, os.O_RDWR)
    os.dup2(null_descriptor, 0)
    _point_output_at(null_descriptor)


def _point_output_at(file_descriptor: int) -> None:
    os.dup2(file_descriptor, 1)
    os.dup2(file_descriptor, 2)


def _write_line(box_name: str, text: str) -> None:
    """Writes a line of the watch's own, with the time, to exit-watch.log."""
    current_time = datetime.now().astimezone().isoformat(timespec="seconds")
    print(f"{current_time} {box_name}: {text}")
