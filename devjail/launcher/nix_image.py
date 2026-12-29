"""The /nix image of the profile: built by the host's nix, loaded into podman."""

from typing import NamedTuple

import podman
import processes
from console import log
from errors import DevjailError

# The host's nix with what flakes need, whatever its nix.conf says.
NIX_COMMAND = ("nix", "--extra-experimental-features", "nix-command flakes")


class ProfileImage(NamedTuple):
    """The image, and what its labels say about the profile in it.

    lib.mkNixImage gives it the labels.
    """

    reference: str
    box_user: str
    box_home: str
    # Store paths: the Home Manager generation, whose activate runs in a new
    # box, and the nix that activate calls.
    activation_package: str
    nix_package: str


def prepare_profile_image(installable: str) -> ProfileImage:
    """The profile's image, built and loaded when podman doesn't have it.

    Its tag evaluates without a build, so the build and the load (most of a
    minute) happen only after a change to the profile.
    """
    log.info("evaluating %s", installable)
    image_name = _evaluate(f"{installable}.imageName", installable)
    image_tag = _evaluate(f"{installable}.imageTag", installable)
    reference = f"localhost/{image_name}:{image_tag}"
    if not podman.image_exists(reference):
        _build_and_load(installable, reference)
    return ProfileImage(
        reference=reference,
        box_user=_read_label(reference, "devjail.user"),
        box_home=_read_label(reference, "devjail.home"),
        activation_package=_read_label(reference, "devjail.activation-package"),
        nix_package=_read_label(reference, "devjail.nix"),
    )


def _evaluate(attribute: str, installable: str) -> str:
    value = processes.read_output(
        *NIX_COMMAND, "eval", "--raw", attribute, show_errors=True
    )
    if value is None:
        raise DevjailError(
            f"evaluating {installable} failed; is it made with lib.mkNixImage?"
        )
    return value


def _build_and_load(installable: str, reference: str) -> None:
    """Builds the script that streams the image, and has podman read it."""
    log.info("building and loading %s (once per change to the profile)", reference)
    image_stream = processes.read_output(
        *(*NIX_COMMAND, "build", "--no-link", "--print-out-paths", installable),
        show_errors=True,
    )
    if not image_stream:
        raise DevjailError(f"building {installable} failed")
    if not processes.run_piped([image_stream], ["podman", "load"]):
        raise DevjailError(f"loading {reference} into podman failed")
    if not podman.image_exists(reference):
        raise DevjailError(
            f"loading the stream of {installable} didn't give {reference}"
        )


def _read_label(reference: str, label_name: str) -> str:
    label_value = podman.read_image_label(reference, label_name)
    if not label_value:
        raise DevjailError(
            f"{reference} lacks the label {label_name}; was it made with "
            "lib.mkNixImage?"
        )
    return label_value
