"""Setting up a project's box: podman run, activate and the self-check."""

import contextlib
import os
import tempfile
from collections.abc import Generator, Iterator

import podman
import processes
from checkout import Checkout
from console import indent_lines, log
from devcontainer import ProjectImage, read_project_image
from errors import DevjailError
from nix_image import ProfileImage, prepare_profile_image
from settings import Settings

# How many of activate's last lines are shown when it fails.
SHOWN_LOG_LINES = 20


def start_box(checkout: Checkout, settings: Settings) -> None:
    """Starts the box and gets it ready for its first shell."""
    podman.remove_stopped_box(checkout.box_name)
    project_image = read_project_image(checkout, settings.default_image)
    profile_image = prepare_profile_image(settings.nix_image)
    log.info("starting %s on %s", checkout.box_name, project_image.name)
    with _stopped_unless_ready(checkout.box_name):
        _run_box(checkout, project_image, profile_image, settings.memory_limit)
        _activate_profile(checkout.box_name, profile_image)
        _check_box(checkout)


@contextlib.contextmanager
def _stopped_unless_ready(box_name: str) -> Generator[None]:
    """Stops the box when its setup fails, or a signal ends it.

    Left half set up, it would be joined by the next devjail, which runs
    neither activate nor the self-check. Around podman run too, so a Ctrl+C
    during it stops what it started.
    """
    try:
        yield
    except BaseException:
        podman.stop_box(box_name, grace_seconds=0)
        raise


def _run_box(
    checkout: Checkout,
    project_image: ProjectImage,
    profile_image: ProfileImage,
    memory_limit: str,
) -> None:
    """Runs the box, with a sleep that keeps it up between shells."""
    has_started = processes.run(
        *("podman", "run", "--detach", "--rm"),
        *("--name", checkout.box_name, "--hostname", checkout.box_name),
        *_limit_arguments(memory_limit),
        *_mount_arguments(checkout, profile_image),
        *_environment_arguments(project_image, profile_image),
        *("--workdir", checkout.root),
        *("--entrypoint", "sleep", project_image.name, "infinity"),
    )
    if not has_started:
        raise DevjailError(f"podman run failed for {checkout.box_name}")


def _limit_arguments(memory_limit: str) -> list[str]:
    """What the box may do and take: the user's own rights, and no more.

    --user with the host's uid, which keep-id alone doesn't give.
    --memory-swap the same as --memory, so no swap on top.
    --pids-limit at podman's own default, set here so it doesn't depend on
    containers.conf.
    --no-hosts leaves the host's name out of /etc/hosts, and
    host.containers.internal with it: the host's addresses still answer, until
    the proxy (step 6 in docs/devjail.md).
    """
    return [
        *("--userns", "keep-id", "--user", f"{os.getuid()}:{os.getgid()}"),
        *("--cap-drop", "all", "--security-opt", "no-new-privileges"),
        *("--memory", memory_limit, "--memory-swap", memory_limit),
        *("--pids-limit", "2048"),
        "--no-hosts",
    ]


def _mount_arguments(checkout: Checkout, profile_image: ProfileImage) -> list[str]:
    """What the box sees of the host: the checkout, the /nix image, its home.

    The checkout is at its host path. .git is a mount of its own, so it can't
    be renamed away, with hooks, info and commondir read-only.

    The home volume has nocopy: podman otherwise copies what the base image
    has at that path into a new volume, and Ubuntu's image has its skeleton
    files in /home/ubuntu, whose .bashrc then blocks activate (it won't
    overwrite a file it doesn't own). With --volume, as that's where podman
    documents it.
    """
    git_directory = checkout.git_directory
    return [
        "--mount",
        f"type=image,source={profile_image.reference},destination=/nix,"
        "subpath=/nix,rw=true",
        *("--volume", f"{checkout.home_volume}:{profile_image.box_home}:nocopy"),
        *_bind_mount(checkout.root),
        *_bind_mount(git_directory),
        *_bind_mount(f"{git_directory}/hooks", readonly=True),
        *_bind_mount(f"{git_directory}/info", readonly=True),
        *_bind_mount(f"{git_directory}/commondir", readonly=True),
    ]


def _bind_mount(path: str, readonly: bool = False) -> list[str]:
    """Mounts a path of the host at the same path in the box."""
    mount = f"type=bind,source={path},target={path}"
    return ["--mount", f"{mount},readonly=true" if readonly else mount]


def _environment_arguments(
    project_image: ProjectImage, profile_image: ProfileImage
) -> list[str]:
    """The box's environment, the project's own containerEnv last.

    USER and HOME are the profile's, with the home volume there, whatever the
    base image calls uid 1000 ("The first Rust box" in docs/devjail.md).
    NIX_REMOTE keeps nix on the image's store. GIT_CONFIG_* stops a branch
    from recording an upstream, a write to .git/config, which is immutable.
    """
    environment = [
        f"USER={profile_image.box_user}",
        f"HOME={profile_image.box_home}",
        "NIX_REMOTE=local",
        "GIT_CONFIG_COUNT=1",
        "GIT_CONFIG_KEY_0=branch.autoSetupMerge",
        "GIT_CONFIG_VALUE_0=false",
        *(f"{name}={value}" for name, value in project_image.environment.items()),
    ]
    return [argument for entry in environment for argument in ("--env", entry)]


def _activate_profile(box_name: str, profile_image: ProfileImage) -> None:
    """Runs the profile's activate in the box.

    At every start, as the user environment it builds went with the last
    box's /nix. It calls nix-env and nix-build from PATH: the image's nix.

    Its output goes to a log, which stays only when activate fails: Home
    Manager says there what stood in its way.
    """
    log_descriptor, log_path = tempfile.mkstemp(prefix="devjail-activate.")
    keep_log = False
    try:
        with open(log_descriptor, "wb") as log_file:
            has_activated = processes.run(
                *podman.box_command(
                    box_name,
                    'PATH="$1/bin:${PATH}" "$2/activate"',
                    profile_image.nix_package,
                    profile_image.activation_package,
                ),
                output_file=log_file,
            )
        if not has_activated:
            keep_log = True
            raise DevjailError(
                "activate failed in the box; stopped it. The end of its output:\n"
                f"{_read_log_end(log_path)}\n"
                f"full log: {log_path}"
            )
    finally:
        if not keep_log:
            os.unlink(log_path)


def _read_log_end(log_path: str) -> str:
    """The log's last lines, indented."""
    with open(log_path, "rb") as log_file:
        log_text = log_file.read().decode(errors="replace")
    log_lines = processes.split_lines(log_text.removesuffix("\n"))
    return indent_lines(log_lines[-SHOWN_LOG_LINES:])


def _check_box(checkout: Checkout) -> None:
    """The self-check, inside the new box: what the launcher set up holds."""
    failures = [
        *_find_store_owner_failures(checkout.box_name),
        *_find_writable_paths(checkout),
        *_find_podman_sockets(checkout.box_name),
    ]
    if failures:
        raise DevjailError(
            f"self-check failed; stopped the box:\n{indent_lines(failures)}"
        )
    # Reported, not refused, until devjail's own seccomp profile denies them.
    if podman.run_in_box(checkout.box_name, "unshare --user true"):
        log.info(
            "note: user namespaces work in the box (podman's seccomp profile; "
            "devjail's own comes in step 5)"
        )


def _find_store_owner_failures(box_name: str) -> Iterator[str]:
    """The box's user must own the store, or nix can't add to it there."""
    box_uid = podman.read_in_box(box_name, "id --user")
    owners_text = podman.read_in_box(
        box_name, 'stat --format "%u" /nix/store /nix/var/nix/db/db.sqlite'
    )
    store_owners = sorted(set((owners_text or "").split()))
    if box_uid is None or store_owners != [box_uid]:
        yield (
            f"the box's user (uid {box_uid}) doesn't own /nix/store and its "
            f"database (owners {' '.join(store_owners)})"
        )


def _find_writable_paths(checkout: Checkout) -> Iterator[str]:
    """What decides what the host's git runs must be read-only in the box."""
    for protected_path in (
        checkout.git_config,
        f"{checkout.git_directory}/hooks",
        f"{checkout.git_directory}/info",
        f"{checkout.git_directory}/commondir",
    ):
        if podman.run_in_box(checkout.box_name, 'test -w "$1"', protected_path):
            yield f"{protected_path} is writable in the box"


def _find_podman_sockets(box_name: str) -> Iterator[str]:
    """A podman or Docker socket would let the box start containers on the host."""
    for socket_path in (
        "/var/run/docker.sock",
        "/run/docker.sock",
        "/run/podman/podman.sock",
        f"/run/user/{os.getuid()}/podman/podman.sock",
    ):
        if podman.run_in_box(box_name, 'test -e "$1"', socket_path):
            yield f"{socket_path} is in the box"
