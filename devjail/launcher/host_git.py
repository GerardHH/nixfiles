"""The host's git in a checkout whose .git a box can write.

For devjail push, which runs with the user's keys: git that runs nothing the
box wrote, and shows the commits as they are.
"""

import os
import re
import subprocess

import paths
import processes
from checkout import Checkout
from errors import DevjailError

# On top of the guard's settings, what only pushing needs:
# - log.mailmap: .mailmap is the box's file, and could show the user's name on
#   its commits.
# - core.commitGraph and the bitmaps: files in .git the box can write, which
#   git trusts for parents and reachability.
# - gc and maintenance: nothing long-running or pruning in a popup.
PUSH_SETTINGS = (
    "log.mailmap=false",
    "core.commitGraph=false",
    "pack.useBitmaps=false",
    "push.useBitmaps=false",
    "gc.auto=0",
    "maintenance.auto=false",
)

# What would point git elsewhere than the checkout's own .git and its objects.
MISLEADING_VARIABLES = (
    "GIT_DIR",
    "GIT_WORK_TREE",
    "GIT_INDEX_FILE",
    "GIT_OBJECT_DIRECTORY",
    "GIT_ALTERNATE_OBJECT_DIRECTORIES",
    "GIT_COMMON_DIR",
    "GIT_NAMESPACE",
    "GIT_SHALLOW_FILE",
    "GIT_REPLACE_REF_BASE",
)


class HostGit:
    """git on a checkout's own .git, whatever the environment says."""

    def __init__(self, checkout: Checkout) -> None:
        settings = (*_read_guard_settings(), *PUSH_SETTINGS)
        self._command = (
            "git",
            f"--git-dir={checkout.git_directory}",
            f"--work-tree={checkout.root}",
            *(argument for setting in settings for argument in ("-c", setting)),
        )
        self._environment = {
            name: value
            for name, value in os.environ.items()
            if name not in MISLEADING_VARIABLES
        }
        # refs/replace is the box's to write, and would show one commit in
        # place of another.
        self._environment["GIT_NO_REPLACE_OBJECTS"] = "1"

    def read(self, *arguments: str, show_errors: bool = False) -> str | None:
        """git's output without its last newline, or None when it fails."""
        return processes.read_output(
            *self._command,
            *arguments,
            show_errors=show_errors,
            environment=self._environment,
        )

    def require(self, *arguments: str) -> str:
        """git's output, where a failure ends the launcher."""
        git_output = self.read(*arguments, show_errors=True)
        if git_output is None:
            raise DevjailError(f"git {arguments[0]} failed")
        return git_output

    def succeeds(self, *arguments: str) -> bool:
        """Whether git exits with 0. What it says is dropped."""
        return self.read(*arguments) is not None

    def run(self, *arguments: str) -> bool:
        """Runs git with its progress and errors shown: whether it worked."""
        return processes.run(*self._command, *arguments, environment=self._environment)

    def start(self, *arguments: str) -> subprocess.Popen[bytes]:
        """Starts git with its output in a pipe, for what may be long."""
        return subprocess.Popen(
            [*self._command, *arguments],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            env=self._environment,
        )


def _read_guard_settings() -> list[str]:
    """DEVJAIL_GIT_SETTINGS from host-shell.bash, as key=value.

    Read from that file rather than kept twice. The array has one setting a
    line, between its parentheses.
    """
    guard_path = paths.guard_path()
    with open(guard_path) as guard_file:
        settings_block = re.search(
            r"^DEVJAIL_GIT_SETTINGS=\(\n(.*?)^\)", guard_file.read(), re.M | re.S
        )
    settings = [
        setting_line.strip()
        for setting_line in (settings_block[1] if settings_block else "").splitlines()
    ]
    if not settings:
        raise DevjailError(f"no git settings in {guard_path}: the package is broken")
    for setting in settings:
        if not re.fullmatch("[A-Za-z][A-Za-z.]*=.+", setting):
            raise DevjailError(f"odd setting in {guard_path}: {setting}")
    return settings
