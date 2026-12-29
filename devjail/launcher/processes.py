"""Running the host's programs: git, podman, lsattr and the like."""

import os
import shutil
import subprocess
from collections.abc import Mapping
from typing import IO

from errors import DevjailError

# How long an interrupted program gets to end by itself.
ENDING_SECONDS = 5


def read_output(
    *command: str,
    show_errors: bool = False,
    environment: Mapping[str, str] | None = None,
) -> str | None:
    """A command's output without its last newline, or None when it fails.

    What it says on stderr is dropped, unless it's to be shown: the caller
    mostly knows what a failure means, and says that instead. It never gets
    the launcher's stdin, which is for the command in the box.
    """
    result = subprocess.run(
        command,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=None if show_errors else subprocess.DEVNULL,
        env=environment,
        check=False,
    )
    return _decode_output(result.stdout) if result.returncode == 0 else None


def read_lines(*command: str) -> list[str]:
    """The lines of a command's output, none when it fails."""
    command_output = read_output(*command)
    return split_lines(command_output) if command_output else []


def split_lines(text: str) -> list[str]:
    """Splits at newlines only.

    str.splitlines also splits at characters a file name may hold, such as a
    form feed.
    """
    return text.split("\n")


def succeeds(*command: str) -> bool:
    """Whether a command exits with 0. Its output is dropped."""
    return read_output(*command) is not None


def run(
    *command: str,
    output_file: IO[bytes] | None = None,
    environment: Mapping[str, str] | None = None,
) -> bool:
    """Runs a command that changes something, and returns whether it worked.

    Its errors are shown, its other output is dropped; both go to the output
    file when there is one.
    """
    process = subprocess.Popen(
        command,
        stdin=subprocess.DEVNULL,
        stdout=output_file or subprocess.DEVNULL,
        stderr=output_file,
        env=environment,
    )
    return _wait_for(process) == 0


def run_piped(source_command: list[str], target_command: list[str]) -> bool:
    """Pipes one command's output into another, and returns whether both worked."""
    source = subprocess.Popen(
        source_command, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE
    )
    target = subprocess.Popen(
        target_command, stdin=source.stdout, stdout=subprocess.DEVNULL
    )
    # Left to the target alone, so the source ends when the target does.
    if source.stdout:
        source.stdout.close()
    target_status = _wait_for(target)
    return _wait_for(source) == 0 and target_status == 0


def _wait_for(process: subprocess.Popen[bytes]) -> int:
    """Waits for a program, and when a signal ends the launcher, for its end.

    With a SIGTERM, where subprocess.run sends a SIGKILL: podman gets to tidy
    up a container it was making.
    """
    try:
        return process.wait()
    except BaseException:
        process.terminate()
        try:
            process.wait(ENDING_SECONDS)
        except subprocess.TimeoutExpired:
            process.kill()
        raise


def require_program(program_name: str, reason: str) -> str:
    """The path of a program, or an error that says what it's needed for."""
    program_path = shutil.which(program_name)
    if program_path is None:
        raise DevjailError(f"{program_name} is missing; {reason}")
    return program_path


def _decode_output(output: bytes) -> str:
    """Output as text, with any path in it as it was.

    subprocess' own text mode turns \\r\\n into \\n, which a path may hold. And
    only one newline goes at the end, as a path may end in one too.
    """
    return os.fsdecode(output).removesuffix("\n")
