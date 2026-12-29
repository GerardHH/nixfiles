"""The launcher's messages on the terminal, by the standard library's logging."""

import logging
import re
from collections.abc import Iterable

log = logging.getLogger("devjail")


class _MessageFormatter(logging.Formatter):
    """Puts `devjail: ` before a message, and `warning: ` before a warning."""

    def format(self, record: logging.LogRecord) -> str:
        level_name = "warning: " if record.levelno == logging.WARNING else ""
        return f"devjail: {level_name}{super().format(record)}"


def set_up_messages() -> None:
    """Sends the log to stderr, apart from what a command in the box prints."""
    message_handler = logging.StreamHandler()
    message_handler.setFormatter(_MessageFormatter())
    log.addHandler(message_handler)
    log.setLevel(logging.INFO)
    _let_failed_messages_go()


def _let_failed_messages_go() -> None:
    """Keeps a message that can't be written from having any effect.

    After a closed tmux pane, stderr is a hung-up terminal, and the launcher
    still has a box to leave. logging would try to print a traceback there.
    Python's -u, in devjail.py's first line, does the rest: with a buffer, the
    unwritten message fails again at the exit and turns the status into 120.
    """
    logging.raiseExceptions = False


def replace_control_characters(text: str) -> str:
    """Text the box wrote, with a ? for each control character.

    They could move the cursor, erase lines or recolour what's around it. Tab
    and newline stay. The second range has ESC's one-character forms too,
    which some terminals take in UTF-8 text.
    """
    return re.sub("[\x00-\x08\x0b-\x1f\x7f-\x9f]", "?", text)


def indent_lines(lines: Iterable[str], indent: str = "  ") -> str:
    """Joins lines, each indented, to go under the first line of a message."""
    return "\n".join(f"{indent}{line}" for line in lines)
