"""A shell in the project's box, or the command after --, until it ends."""

import contextlib
import functools
import os
import subprocess

import paths
from checkout import Checkout
from exit_watch import start_exit_watch
from leaving import SHELL_MARKER, leave_box
from signals import wait_through_ctrl_c
from tmux import marked_pane


def open_shell(checkout: Checkout, requested_command: list[str]) -> int:
    """Runs a shell or the command in the running box, then leaves the box.

    Returns the shell's status, or the command's.

    The box is left by the launcher after a shell that ended, and by the exit
    watch after a launcher that did. The watch is told only at the end: a
    launcher killed while it leaves has the watch do it again, which changes
    nothing.
    """
    own_shell_name = _name_own_shell()
    leave_this_box = functools.partial(leave_box, checkout, own_shell_name)
    needs_terminal = _needs_terminal(requested_command)
    exec_command = [
        *("podman", "exec", "--interactive"),
        *("--workdir", _find_shell_folder(checkout)),
        *(_terminal_arguments() if needs_terminal else []),
        checkout.box_name,
        *_box_shell_command(own_shell_name, requested_command),
    ]
    exit_watch = start_exit_watch(checkout.box_name, leave_this_box)
    # The mark only with a terminal, as only then is the command what the pane
    # shows, not a script's step that happens to run there.
    with marked_pane(checkout) if needs_terminal else contextlib.nullcontext():
        shell_status = wait_through_ctrl_c(subprocess.Popen(exec_command))
    leave_this_box()
    exit_watch.finish()
    return shell_status


def _name_own_shell() -> str:
    """A name for this launcher's own shell, for argv[0] in the box.

    By it the launcher finds the shell it left behind in the box after a
    closed pane. The process id is unique among the host's running launchers,
    the random number tells apart one that gets the same id later.
    """
    random_number = int.from_bytes(os.urandom(4))
    return f"{SHELL_MARKER}:{os.getpid()}.{random_number}"


def _needs_terminal(requested_command: list[str]) -> bool:
    """A shell always does, a command only when stdin and stdout are both one.

    A terminal in the box would echo a pipe's input, take its control bytes
    for keys (Ctrl+C, Ctrl+D) and turn the output's newlines into \\r\\n, and
    podman warns when stdin isn't one.
    """
    return not requested_command or (os.isatty(0) and os.isatty(1))


def _terminal_arguments() -> list[str]:
    return ["--tty", "--env", f"TERM={os.environ.get('TERM') or 'xterm-256color'}"]


def _find_shell_folder(checkout: Checkout) -> str:
    """The current folder, mounted at the same path; else the checkout's root."""
    current_folder = os.path.realpath(os.getcwd())
    if paths.is_within(current_folder, checkout.root):
        return current_folder
    return checkout.root


def _box_shell_command(own_shell_name: str, requested_command: list[str]) -> list[str]:
    """The bash in the box, with this launcher's name for it as argv[0].

    A command runs in a login shell, for the profile's PATH, and isn't the
    last of its -c string: bash would exec that one in its own place, dropping
    the name, and the box would count as empty while the command runs. The
    exit after it keeps the named bash waiting, and passes the status on.
    """
    if not requested_command:
        return ["bash", "-c", 'exec -a "$1" bash --login', "bash", own_shell_name]
    return [
        *("bash", "-c", 'exec -a "$1" bash --login -c "$2" "$1" "${@:3}"', "bash"),
        *(own_shell_name, '"$@"; exit "$?"', *requested_command),
    ]
