"""The project's .devcontainer/devcontainer.json, a JSON file.

The box can write it, and the host reads it. So only the image and
containerEnv are taken from it, nothing that would run on the host or widen
the box ("Starting a box" in devjail/README.md).
"""

import json
import os
from typing import NamedTuple, cast

from checkout import Checkout
from console import log
from errors import DevjailError


class ProjectImage(NamedTuple):
    """The image a project's box runs on, and what goes in its environment."""

    name: str
    environment: dict[str, str]


def read_project_image(checkout: Checkout, default_image: str) -> ProjectImage:
    """What devcontainer.json says, or the default image without one."""
    devcontainer_file = f"{checkout.root}/.devcontainer/devcontainer.json"
    if not os.path.isfile(devcontainer_file):
        return ProjectImage(default_image, {})
    values = _read_values(devcontainer_file)
    image_name = values.get("image")
    if not isinstance(image_name, str) or not image_name:
        raise DevjailError(
            f"{devcontainer_file} has no image; devjail doesn't build Dockerfiles yet"
        )
    # podman would take it for one more of podman run's options.
    if image_name.startswith("-"):
        raise DevjailError(f"{devcontainer_file} has an image that's an option")
    environment = _read_environment(values, devcontainer_file)
    if "postCreateCommand" in values:
        log.warning(
            "postCreateCommand isn't run yet; run it in the box by hand if the "
            "project needs it"
        )
    return ProjectImage(image_name, environment)


def _read_values(devcontainer_file: str) -> dict[str, object]:
    """The file's JSON object.

    The format allows comments (JSONC), which Python's json refuses; refused
    here too, rather than stripped by a parser in the launcher.
    """
    with open(devcontainer_file, "rb") as opened_file:
        file_content = opened_file.read()
    try:
        values: object = json.loads(file_content)
    # RecursionError: a file nested too deep for the parser.
    except (ValueError, RecursionError) as error:
        raise DevjailError(
            f"{devcontainer_file} isn't plain JSON (comments or trailing commas?): "
            f"{error}"
        ) from error
    if not isinstance(values, dict):
        raise DevjailError(f"{devcontainer_file} isn't a JSON object")
    # JSON's keys are always text.
    return cast(dict[str, object], values)


def _read_environment(
    values: dict[str, object], devcontainer_file: str
) -> dict[str, str]:
    """containerEnv, a value that isn't text as JSON writes it, e.g. true."""
    environment = values.get("containerEnv")
    if environment is None or environment is False:
        return {}
    if not isinstance(environment, dict):
        raise DevjailError(f"containerEnv in {devcontainer_file} isn't a JSON object")
    return {
        name: value if isinstance(value, str) else json.dumps(value)
        for name, value in cast(dict[str, object], environment).items()
    }
