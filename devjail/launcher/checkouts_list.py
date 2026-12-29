"""The list of every checkout that has had a box, for host-shell.bash.

One path a line. It tells the host's shell where a box may have planted a
repository. A line goes only by devjail remove, as what a box planted stays
while the folder does.
"""

import os

import paths
import processes
from checkout import Checkout


def add(checkout: Checkout) -> None:
    """Lists the checkout, once. Before any box sees it."""
    if checkout.root in _read_roots():
        return
    list_path = _list_path()
    os.makedirs(os.path.dirname(list_path), exist_ok=True)
    with open(list_path, "ab") as list_file:
        list_file.write(os.fsencode(checkout.root) + b"\n")


def remove(checkout: Checkout) -> None:
    """Takes the checkout off the list, if it's there."""
    listed_roots = _read_roots()
    if checkout.root not in listed_roots:
        return
    with open(_list_path(), "wb") as list_file:
        for listed_root in listed_roots:
            if listed_root != checkout.root:
                list_file.write(os.fsencode(listed_root) + b"\n")


def _list_path() -> str:
    return f"{paths.state_folder()}/checkouts"


def _read_roots() -> list[str]:
    try:
        with open(_list_path(), "rb") as list_file:
            list_content = os.fsdecode(list_file.read())
    except FileNotFoundError:
        return []
    return [
        listed_root
        for listed_root in processes.split_lines(list_content)
        if listed_root
    ]
