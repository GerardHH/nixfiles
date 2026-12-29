"""The user's folders, the launcher's own, and comparing paths."""

import os

from errors import DevjailError


def home_folder() -> str:
    """$HOME as it's written, for paths below it."""
    home = os.environ.get("HOME")
    if not home:
        raise DevjailError("HOME isn't set")
    return home


def config_folder() -> str:
    """Where the settings are; mounted into no box."""
    # `or`: an empty XDG variable counts as unset.
    config_home = os.environ.get("XDG_CONFIG_HOME") or f"{home_folder()}/.config"
    return f"{config_home}/devjail"


def state_folder() -> str:
    """Where the list of checkouts is; mounted into no box."""
    state_home = os.environ.get("XDG_STATE_HOME") or f"{home_folder()}/.local/state"
    return f"{state_home}/devjail"


def launcher_folder() -> str:
    """The folder of these modules, by its real path."""
    return os.path.dirname(os.path.realpath(__file__))


def guard_path() -> str:
    """host-shell.bash, in the devjail folder above this one."""
    return f"{os.path.dirname(launcher_folder())}/host-shell.bash"


def tools_folder() -> str:
    """The programs the package brings along; not there in the checkout."""
    return f"{os.path.dirname(launcher_folder())}/tools"


def expand_home(path: str) -> str:
    """Puts the home folder in place of a leading ~."""
    return home_folder() + path[1:] if path.startswith("~") else path


def is_within(path: str, folder: str) -> bool:
    """Whether a path is the folder or something below it, both real paths."""
    # With the slash, so /work doesn't hold /workshop.
    return path == folder or path.startswith(folder.rstrip("/") + "/")
