"""devjail's own settings: ~/.config/devjail/settings.json, a JSON file.

One JSON object, under $XDG_CONFIG_HOME when that's set. It's the user's, for
every project, and usually written by the Home Manager module
(host-module.nix), not by hand. No box can reach it.

Not to be confused with a project's .devcontainer/devcontainer.json, which the
box can write (devcontainer.py).
"""

import json
import os
import re
from typing import NamedTuple, cast

import paths
from errors import DevjailError

UBUNTU_IMAGE = "docker.io/library/ubuntu:24.04"
DEFAULT_MEMORY_RESERVE_GIB = "6"
# With less, a box can't run rust-analyzer. A reserve that leaves less is refused,
# as a mistake in the settings.
SMALLEST_BOX_GIB = 2
KIB_PER_GIB = 1024 * 1024


class Settings(NamedTuple):
    """The settings, with what's missing filled in.

    By their names in settings.json:

    nixImage: flake installable of the profile's /nix image, made with
        lib.mkNixImage, e.g. "/home/user/dotfiles#nix-image-rust". Required,
        unless DEVJAIL_NIX_IMAGE is set, which goes before it.
    defaultImage: image for a project without a devcontainer.json; Ubuntu
        when it's missing.
    memoryLimit: the box's memory, in podman's format ("16g"), with no swap
        on top. When it's missing, the host's memory but hostMemoryReserveGiB.
    hostMemoryReserveGiB: what a box leaves the host, without memoryLimit; 6
        when it's missing.
    refusePaths: checkouts at or below these paths never get a box, e.g.
        work's, which may not go to the box's agent. A leading ~ is the home
        folder.
    """

    # The JSON file itself, to name in messages.
    settings_file: str
    nix_image: str
    default_image: str
    memory_limit: str
    refuse_paths: list[str]


def read_settings() -> Settings:
    """Reads settings.json and DEVJAIL_NIX_IMAGE, which goes before it."""
    settings_file = f"{paths.config_folder()}/settings.json"
    values = _read_values(settings_file)
    nix_image = os.environ.get("DEVJAIL_NIX_IMAGE") or _read_text(
        values, "nixImage", settings_file
    )
    if not nix_image:
        raise DevjailError(
            f"no /nix image: set nixImage in {settings_file}, or DEVJAIL_NIX_IMAGE"
        )
    return Settings(
        settings_file=settings_file,
        nix_image=nix_image,
        default_image=_read_text(values, "defaultImage", settings_file) or UBUNTU_IMAGE,
        memory_limit=_read_text(values, "memoryLimit", settings_file)
        or _limit_from_reserve(
            _read_text(values, "hostMemoryReserveGiB", settings_file)
            or DEFAULT_MEMORY_RESERVE_GIB,
            settings_file,
        ),
        refuse_paths=_read_refuse_paths(values, settings_file),
    )


def _read_values(settings_file: str) -> dict[str, object]:
    """The JSON object in the file, empty when there's no file.

    DEVJAIL_NIX_IMAGE may be all that's needed then.
    """
    if not os.path.isfile(settings_file):
        return {}
    with open(settings_file, "rb") as opened_file:
        file_content = opened_file.read()
    try:
        values: object = json.loads(file_content)
    # RecursionError: a file nested too deep for the parser.
    except (ValueError, RecursionError) as error:
        raise DevjailError(f"{settings_file} isn't a JSON object: {error}") from error
    if not isinstance(values, dict):
        raise DevjailError(f"{settings_file} isn't a JSON object")
    # JSON's keys are always text.
    return cast(dict[str, object], values)


def _read_text(values: dict[str, object], name: str, settings_file: str) -> str:
    """One setting as text, empty when it's missing, null or false."""
    value = values.get(name)
    if value is None or value is False:
        return ""
    if isinstance(value, str):
        return value
    # A number too, e.g. a memoryLimit in bytes. bool is an int in Python.
    if isinstance(value, int | float) and value is not True:
        return json.dumps(value)
    raise DevjailError(f"{name} in {settings_file} is neither text nor a number")


def _read_refuse_paths(values: dict[str, object], settings_file: str) -> list[str]:
    """refusePaths, without empty ones, which would mean the current directory.

    Anything else than a list of texts is an error, e.g. one path without the
    brackets: skipping what can't be read would give a box to a checkout that
    may not have one.
    """
    value = values.get("refusePaths")
    if value is None or value is False:
        return []
    not_a_list = DevjailError(f"refusePaths in {settings_file} isn't a list of paths")
    if not isinstance(value, list):
        raise not_a_list
    refuse_paths: list[str] = []
    for refuse_path in cast(list[object], value):
        if not isinstance(refuse_path, str):
            raise not_a_list
        if refuse_path:
            refuse_paths.append(refuse_path)
    return refuse_paths


def _limit_from_reserve(reserve_gib: str, settings_file: str) -> str:
    """The host's memory but a reserve, in podman's format.

    A Rust build or rust-analyzer can take all of the host's memory; at the
    limit the kernel kills in the box, not on the host. By default the box
    gets all but a reserve for the host's desktop, browser and terminals, as
    a build that runs out of memory fails, and a share such as half can be
    too little. A fixed reserve, not a share, so it fits laptops of any size.
    The reserve isn't kept free for the host: what the host takes beyond it
    while the box is at its limit goes to swap, while the box gets none.
    """
    if not re.fullmatch("[0-9]+", reserve_gib):
        raise DevjailError(
            f"hostMemoryReserveGiB in {settings_file} isn't a whole number of GiB: "
            f"{reserve_gib}"
        )
    host_memory_kib = _read_host_memory_kib()
    box_memory_kib = host_memory_kib - int(reserve_gib) * KIB_PER_GIB
    if box_memory_kib < SMALLEST_BOX_GIB * KIB_PER_GIB:
        raise DevjailError(
            f"the host has {host_memory_kib // KIB_PER_GIB} GiB; a reserve of "
            f"{reserve_gib} GiB leaves a box under {SMALLEST_BOX_GIB} GiB. Set "
            "memoryLimit or a smaller hostMemoryReserveGiB"
        )
    return f"{box_memory_kib}k"


def _read_host_memory_kib() -> int:
    with open("/proc/meminfo", encoding="ascii") as memory_file:
        total_memory = re.search(
            "^MemTotal: *([0-9]+) kB$", memory_file.read(), re.MULTILINE
        )
    if total_memory is None:
        raise DevjailError(
            "can't read the host's memory from /proc/meminfo; set memoryLimit"
        )
    return int(total_memory[1])
