#!/usr/bin/env -S python3 -ISBuXutf8
"""devjail's launcher: the program to run. Its command line is in main.py.

The first line's options, in one word as a shebang takes one argument:

-I       isolated: Python imports nothing from the current directory,
         PYTHONPATH or the user's site-packages (refuse_unless_isolated).
-S       no site-packages at all, so the standard library is all there is.
-B       no __pycache__ folders in the checkout it runs from.
-u       no buffer for output (_let_failed_messages_go in console.py).
-X utf8  text is UTF-8 whatever the locale, and bytes that aren't UTF-8
         survive in paths, so a path reaches git and podman as it was.
"""

import os
import sys


def refuse_unless_isolated() -> None:
    """Ends a Python that was started without -I.

    The launcher runs on the host, outside the box, but starts in a checkout
    the agent in the box can write. A Python that isn't isolated may import
    from there, e.g. through a relative PYTHONPATH: a json.py the agent
    planted would then run on the host, with the user's rights, and the box
    would guard nothing.

    By the time this runs, such a module may have run already. The check is
    for a wrapper or a package that loses the option: that fails at its first
    try, instead of going unnoticed.
    """
    if not sys.flags.isolated:
        sys.exit(
            "devjail: refusing to run: Python isn't isolated (python3 -I). An agent "
            "can plant a Python module in the checkout, such as json.py, and without "
            "-I that could run here on the host, outside the box. Run devjail.py "
            "itself: its first line sets the option."
        )


def add_launcher_folder() -> None:
    """Lets Python find the launcher's modules, beside this file.

    Isolated mode leaves the script's own folder out as well. It goes last, so
    no module there can stand in for one of the standard library.
    """
    sys.path.append(os.path.dirname(os.path.realpath(__file__)))


def run_launcher() -> int:
    """Runs the launcher, imported only now that Python can find it."""
    from main import main

    return main(sys.argv[1:])


if __name__ == "__main__":
    refuse_unless_isolated()
    add_launcher_folder()
    sys.exit(run_launcher())
