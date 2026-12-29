"""What the launcher asks of the host's podman."""

from typing import NamedTuple

import processes


class BoxProcess(NamedTuple):
    """A process in a box, by its ids there, not the host's."""

    process_id: str
    process_group: str
    # argv[0], the name it was started by.
    name: str


def box_is_running(box_name: str) -> bool:
    """Whether the box is up; a box podman doesn't know isn't."""
    running_state = processes.read_output(
        "podman", "container", "inspect", "--format", "{{.State.Running}}", box_name
    )
    return running_state == "true"


def stop_box(box_name: str, grace_seconds: int) -> None:
    """Stops the box, which its --rm then removes, if it's there."""
    processes.succeeds("podman", "stop", "--time", str(grace_seconds), box_name)


def remove_stopped_box(box_name: str) -> None:
    """Removes a box that stopped without its --rm, e.g. after a crash."""
    processes.succeeds("podman", "rm", "--force", box_name)


def list_box_processes(box_name: str) -> list[BoxProcess] | None:
    """The processes in the box, or None when podman can't list them.

    podman top looks from the box's pid namespace, so the ids are good for a
    kill in the box.
    """
    process_table = processes.read_output(
        "podman", "top", box_name, "pid", "pgid", "args"
    )
    if process_table is None:
        return None
    # The first line has the columns' names. A process without arguments has
    # no third field.
    table_rows = (line.split() for line in processes.split_lines(process_table)[1:])
    return [BoxProcess(*fields[:3]) for fields in table_rows if len(fields) >= 3]


def run_in_box(box_name: str, box_script: str, *arguments: str) -> bool:
    """Whether a bash command line succeeds in the box, its arguments as $1 on."""
    return read_in_box(box_name, box_script, *arguments) is not None


def read_in_box(box_name: str, box_script: str, *arguments: str) -> str | None:
    """The output of a bash command line in the box, or None when it fails."""
    return processes.read_output(*box_command(box_name, box_script, *arguments))


def box_command(box_name: str, box_script: str, *arguments: str) -> list[str]:
    """The command that runs a bash command line in the box."""
    return ["podman", "exec", box_name, "bash", "-c", box_script, "bash", *arguments]


def image_exists(reference: str) -> bool:
    """Whether podman has the image."""
    return processes.succeeds("podman", "image", "exists", reference)


def read_image_label(reference: str, label_name: str) -> str | None:
    """An image's label, or None when it hasn't got it."""
    label_value = processes.read_output(
        *("podman", "image", "inspect"),
        *("--format", f'{{{{index .Labels "{label_name}"}}}}', reference),
    )
    return None if label_value == "<no value>" else label_value


def volume_exists(volume_name: str) -> bool:
    """Whether podman has a volume by that name."""
    return processes.succeeds("podman", "volume", "exists", volume_name)
