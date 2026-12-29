"""The signals that end the launcher: Ctrl+C, a closed pane and a kill.

By default SIGHUP and SIGTERM end Python on the spot, without its finally
blocks. While a box is set up or a shell runs, they raise EndedBySignal
instead, so what needs undoing is undone by the code that did it.
"""

import os
import signal
import subprocess
from collections.abc import Callable
from types import FrameType
from typing import NoReturn

ENDING_SIGNALS = (signal.SIGHUP, signal.SIGINT, signal.SIGTERM)


class EndedBySignal(BaseException):
    """A signal ends the launcher: main ends it by that signal, once undone.

    A BaseException, as KeyboardInterrupt is, so no `except OSError` or
    `except Exception` on the way takes it for a failure to deal with.
    """

    def __init__(self, signal_number: int) -> None:
        super().__init__(signal_number)
        self.signal_number = signal_number


def raise_on_signals() -> None:
    """Has the first of the signals raise EndedBySignal, wherever it comes."""
    for signal_number in ENDING_SIGNALS:
        # One that's ignored from the start stays so, e.g. by nohup.
        if signal.getsignal(signal_number) != signal.SIG_IGN:
            signal.signal(signal_number, _raise_once)


def _raise_once(signal_number: int, _frame: FrameType | None) -> NoReturn:
    """Raises EndedBySignal, and ignores what comes after.

    The host's bash in a closed pane sends a second SIGHUP a moment after the
    first, to the launcher and to the programs it runs. Those inherit that
    it's ignored, so a podman stop on the way out finishes.
    """
    ignore_signals()
    raise EndedBySignal(signal_number)


def ignore_signals() -> None:
    """Ignores the signals from here on, in the programs started later too."""
    for signal_number in ENDING_SIGNALS:
        signal.signal(signal_number, signal.SIG_IGN)


def end_by_signal(signal_number: int) -> NoReturn:
    """Ends the launcher by the signal it got, so its parent sees which."""
    signal.signal(signal_number, signal.SIG_DFL)
    os.kill(os.getpid(), signal_number)
    raise SystemExit(128 + signal_number)


def wait_through_ctrl_c(
    process: subprocess.Popen[bytes], meanwhile: Callable[[], None] | None = None
) -> int:
    """Waits for a program the terminal sends the Ctrl+C to as well.

    It decides what the Ctrl+C means, as a shell leaves that to the program it
    runs: one that dies of it ends the launcher too, one that handles it goes
    on. Returns its status as a shell gives it, 128 and up for a signal.

    meanwhile is what the launcher does for the program before the wait, such
    as feeding its input.
    """
    interrupted = False

    def note_interrupt(_signal_number: int, _frame: FrameType | None) -> None:
        nonlocal interrupted
        interrupted = True

    previous_handler = signal.getsignal(signal.SIGINT)
    if previous_handler != signal.SIG_IGN:
        signal.signal(signal.SIGINT, note_interrupt)
    if meanwhile is not None:
        meanwhile()
    return_code = process.wait()
    # Not in a finally: when another signal ended the wait, SIGINT is ignored
    # by now, and stays so.
    signal.signal(signal.SIGINT, previous_handler)
    if interrupted and return_code == -signal.SIGINT:
        _raise_once(signal.SIGINT, None)
    return 128 - return_code if return_code < 0 else return_code
