#!/usr/bin/env -S python3 -ISBuXutf8
"""Unit tests of the launcher's modules (launcher/), for what the suites don't
reach from the outside, or what launcher.sh, which takes those too, doesn't do.

Usage:
  devjail/tests/unit_test.py [unittest's options]

  Needs Python only. The first line's options are explained in
  launcher/devjail.py.
"""

import json
import os
import signal
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.append(
    os.path.join(os.path.dirname(os.path.realpath(__file__)), "..", "launcher")
)

import host_git
import leaving
import paths
import push_checks
import signals
from checkout import Checkout
from command_line import parse_arguments
from console import replace_control_characters
from devcontainer import ProjectImage, read_project_image
from errors import DevjailError
from podman import BoxProcess
from settings import Settings, read_settings


class CheckoutTest(unittest.TestCase):
    def test_box_name_is_what_existing_home_volumes_have(self) -> None:
        # Written out, so a change to how names are made fails here: it would
        # leave every project without its home volume. The hash is sha256sum's.
        self.assertEqual(
            Checkout("/home/user/prójéct one").box_name,
            "devjail-pr--j--ct-one-c4d4a021",
        )

    def test_a_path_that_is_not_utf8_has_a_name(self) -> None:
        # As the system gives such a path: its bytes, kept as surrogates.
        checkout = Checkout(os.fsdecode(b"/home/user/caf\xe9"))
        self.assertRegex(checkout.box_name, "^devjail-caf--[0-9a-f]{8}$")


class PathsTest(unittest.TestCase):
    def test_is_within(self) -> None:
        self.assertTrue(paths.is_within("/work", "/work"))
        self.assertTrue(paths.is_within("/work/project", "/work"))
        self.assertFalse(paths.is_within("/workshop", "/work"))
        self.assertFalse(paths.is_within("/work", "/work/project"))

    def test_everything_is_within_the_root(self) -> None:
        # launcher.sh compared with "//", so refusePaths ["/"] refused nothing.
        self.assertTrue(paths.is_within("/work", "/"))


class SettingsTest(unittest.TestCase):
    def read(self, values: dict[str, object]) -> Settings:
        """Reads these settings from a scratch folder, and nothing else."""
        with tempfile.TemporaryDirectory() as config_home:
            os.mkdir(f"{config_home}/devjail")
            settings_path = f"{config_home}/devjail/settings.json"
            with open(settings_path, "w", encoding="utf-8") as settings_file:
                json.dump({"nixImage": "flake#image", **values}, settings_file)
            environment = {"XDG_CONFIG_HOME": config_home}
            with mock.patch.dict(os.environ, environment, clear=True):
                return read_settings()

    def test_refuse_paths_that_cannot_be_read_are_refused(self) -> None:
        # Skipped, as launcher.sh did, they'd give a refused checkout a box.
        for refuse_paths in ("~/work", {"path": "~/work"}, [["~/work"]], [1], True):
            with (
                self.subTest(refuse_paths=refuse_paths),
                self.assertRaisesRegex(DevjailError, "isn't a list of paths"),
            ):
                self.read({"refusePaths": refuse_paths, "memoryLimit": "3g"})

    def test_refuse_paths_may_be_missing_or_null(self) -> None:
        # null and an empty path, as the Home Manager module may write them.
        self.assertEqual(self.read({"memoryLimit": "3g"}).refuse_paths, [])
        settings = self.read({"refusePaths": None, "memoryLimit": "3g"})
        self.assertEqual(settings.refuse_paths, [])
        settings = self.read({"refusePaths": ["", "~/work"], "memoryLimit": "3g"})
        self.assertEqual(settings.refuse_paths, ["~/work"])

    def test_a_memory_limit_in_bytes_may_be_a_number(self) -> None:
        self.assertEqual(
            self.read({"memoryLimit": 8589934592}).memory_limit, "8589934592"
        )

    def test_a_setting_of_another_kind_is_refused(self) -> None:
        for memory_limit in (True, ["3g"], {"limit": "3g"}):
            with (
                self.subTest(memory_limit=memory_limit),
                self.assertRaisesRegex(DevjailError, "neither text nor a number"),
            ):
                self.read({"memoryLimit": memory_limit})


class DevcontainerTest(unittest.TestCase):
    def read(self, values: object) -> ProjectImage:
        """Reads a devcontainer.json with these values from a scratch checkout."""
        with tempfile.TemporaryDirectory() as checkout_root:
            os.mkdir(f"{checkout_root}/.devcontainer")
            devcontainer_path = f"{checkout_root}/.devcontainer/devcontainer.json"
            with open(devcontainer_path, "w", encoding="utf-8") as devcontainer_file:
                json.dump(values, devcontainer_file)
            return read_project_image(Checkout(checkout_root), "default:1")

    def test_an_image_that_is_an_option_is_refused(self) -> None:
        # podman run would take it for an option, and infinity for the image.
        with self.assertRaisesRegex(DevjailError, "an image that's an option"):
            self.read({"image": "--rootfs"})

    def test_environment_values_that_are_not_text(self) -> None:
        # As launcher.sh passed them, and a line break, which it couldn't.
        project_image = self.read(
            {
                "image": "project:1",
                "containerEnv": {"NUMBER": 5, "FLAG": True, "LINES": "one\ntwo"},
            }
        )
        self.assertEqual(
            project_image.environment,
            {"NUMBER": "5", "FLAG": "true", "LINES": "one\ntwo"},
        )

    def test_what_is_not_an_object_is_refused(self) -> None:
        for values in (["project:1"], {"image": "project:1", "containerEnv": ["A=b"]}):
            with (
                self.subTest(values=values),
                self.assertRaisesRegex(DevjailError, "isn't a JSON object"),
            ):
                self.read(values)


class ControlCharactersTest(unittest.TestCase):
    def test_escape_codes_are_replaced(self) -> None:
        self.assertEqual(replace_control_characters("a\x1b[2Kb\rc\x7f"), "a?[2Kb?c?")

    def test_one_character_escape_codes_are_replaced(self) -> None:
        self.assertEqual(replace_control_characters("a\x9b2Kb"), "a?2Kb")

    def test_other_text_stays(self) -> None:
        self.assertEqual(replace_control_characters("é\t…\n"), "é\t…\n")


class GuardSettingsTest(unittest.TestCase):
    """push's git settings from host-shell.bash: a broken file ends the push."""

    def setUp(self) -> None:
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.guard_path = f"{folder.name}/host-shell.bash"
        patched_path = mock.patch("paths.guard_path", return_value=self.guard_path)
        patched_path.start()
        self.addCleanup(patched_path.stop)

    def start_git(self, guard_text: str) -> None:
        with open(self.guard_path, "w") as guard_file:
            guard_file.write(guard_text)
        host_git.HostGit(Checkout("/project"))

    def test_settings_are_read(self) -> None:
        self.start_git("DEVJAIL_GIT_SETTINGS=(\n    core.hooksPath=/dev/null\n)\n")

    def test_a_file_without_settings_is_refused(self) -> None:
        for guard_text in ("", "DEVJAIL_GIT_SETTINGS=(\n)\n"):
            with self.assertRaisesRegex(DevjailError, "no git settings"):
                self.start_git(guard_text)

    def test_a_line_that_is_no_setting_is_refused(self) -> None:
        with self.assertRaisesRegex(DevjailError, "odd setting"):
            self.start_git("DEVJAIL_GIT_SETTINGS=(\n    $(date)\n)\n")


class SymlinkSearchTest(unittest.TestCase):
    """push refuses a symlink anywhere in .git, however deep."""

    def setUp(self) -> None:
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.checkout = Checkout(folder.name)
        os.mkdir(self.checkout.git_directory)

    def test_a_deep_symlink_is_found(self) -> None:
        # Deeper than Python's limit for a function that calls itself, which
        # os.makedirs is too.
        deep_folder = self.checkout.git_directory
        for _ in range(1200):
            deep_folder += "/d"
            os.mkdir(deep_folder)
        push_checks.refuse_misleading_files(self.checkout)
        os.symlink("/", f"{deep_folder}/link")
        with self.assertRaisesRegex(DevjailError, "is a symlink"):
            push_checks.refuse_misleading_files(self.checkout)

    def test_a_folder_that_cannot_be_read_ends_the_push(self) -> None:
        with (
            mock.patch("os.scandir", side_effect=PermissionError),
            self.assertRaises(PermissionError),
        ):
            push_checks.refuse_misleading_files(self.checkout)


class PushArgumentsTest(unittest.TestCase):
    def test_only_the_popup_waits(self) -> None:
        self.assertFalse(parse_arguments(["push"]).wait)
        self.assertTrue(parse_arguments(["push", "--wait", "/project"]).wait)
        self.assertFalse(parse_arguments(["--", "push", "--wait"]).wait)


class FakeBox:
    """A box for leave_box: its processes in each round, and what it's asked.

    Processes are written as podman top prints them, "pid pgid argv0". After
    the last round given, they stay as they are. None: podman can't list them.
    """

    def __init__(self, *rounds: list[str] | None, is_running: bool = True) -> None:
        self.rounds = list(rounds)
        self.is_running = is_running
        self.calls: list[str] = []

    def list_box_processes(self, _box_name: str) -> list[BoxProcess] | None:
        processes = self.rounds.pop(0) if len(self.rounds) > 1 else self.rounds[0]
        if processes is None:
            return None
        return [BoxProcess(*process.split()) for process in processes]

    def box_is_running(self, _box_name: str) -> bool:
        return self.is_running

    def stop_box(self, _box_name: str, grace_seconds: int) -> None:
        self.calls.append(f"stop after {grace_seconds} s")

    def scan(self, _checkout: Checkout) -> None:
        self.calls.append("scan")

    def run_in_box(self, _box_name: str, _box_script: str, *arguments: str) -> bool:
        self.calls.append(" ".join(("signal", *arguments)))
        return True


class LeaveBoxTest(unittest.TestCase):
    SLEEP = "1 1 sleep"
    OWN = "12 12 devjail-shell:own"
    OTHER = "30 30 devjail-shell:other"

    def leave(self, box: FakeBox) -> list[str]:
        """What leave_box asks of the box; "scan" for the scan of the checkout."""
        with (
            mock.patch.object(leaving, "podman", box),
            mock.patch("time.sleep"),
            mock.patch.object(leaving, "warn_about_checkout", box.scan),
        ):
            leaving.leave_box(Checkout("/checkout"), "devjail-shell:own")
        return box.calls

    def test_the_last_one_out_stops_the_box(self) -> None:
        calls = self.leave(FakeBox([self.SLEEP, self.OWN]))
        self.assertEqual(calls, ["stop after 2 s", "scan"])

    def test_a_shell_that_ended_beside_another_leaves_the_box_alone(self) -> None:
        self.assertEqual(self.leave(FakeBox([self.SLEEP, self.OTHER])), [])

    def test_a_shell_left_behind_gets_a_hangup_with_its_group(self) -> None:
        box = FakeBox([self.OWN, self.OTHER], [self.OTHER])
        self.assertEqual(self.leave(box), ["signal HUP -12"])

    def test_a_shell_that_leads_no_group_gets_it_alone(self) -> None:
        # Its group is another program's, which has nothing to do with it.
        box = FakeBox(["12 7 devjail-shell:own", self.OTHER], [self.OTHER])
        self.assertEqual(self.leave(box), ["signal HUP 12"])

    def test_a_forked_subshell_is_not_taken_for_the_shell(self) -> None:
        # It has its parent's argv[0], before or after it in the list.
        subshell = "15 12 devjail-shell:own"
        for processes in ([self.OWN, subshell], [subshell, self.OWN]):
            with self.subTest(processes=processes):
                box = FakeBox([*processes, self.OTHER], [self.OTHER])
                self.assertEqual(self.leave(box), ["signal HUP -12"])

    def test_a_shell_that_outlives_the_hangup_is_killed(self) -> None:
        # And one that outlives that too is given up on, with the box up.
        box = FakeBox([self.OWN, self.OTHER])
        self.assertEqual(self.leave(box), ["signal HUP -12", "signal KILL -12"])

    def test_a_shell_that_leaves_meanwhile_is_counted_again(self) -> None:
        # Its launcher still saw this one's shell, so it left the box up.
        box = FakeBox([self.OWN, self.OTHER], [self.SLEEP])
        self.assertEqual(self.leave(box), ["signal HUP -12", "stop after 2 s", "scan"])

    def test_a_running_box_that_cannot_be_listed_is_not_stopped(self) -> None:
        self.assertEqual(self.leave(FakeBox(None)), [])

    def test_a_box_that_is_gone_is_only_scanned_for(self) -> None:
        self.assertEqual(self.leave(FakeBox(None, is_running=False)), ["scan"])


class CtrlCTest(unittest.TestCase):
    def setUp(self) -> None:
        # A signal that ends the launcher has it ignore the next ones.
        for signal_number in signals.ENDING_SIGNALS:
            self.addCleanup(
                signal.signal, signal_number, signal.getsignal(signal_number)
            )
        signals.raise_on_signals()

    def wait_for(self, bash_script: str) -> int:
        """Waits for a script that sends this test a Ctrl+C, as $PPID."""
        process = subprocess.Popen(["bash", "-c", bash_script])
        self.addCleanup(process.wait)
        return signals.wait_through_ctrl_c(process)

    def test_a_program_that_handles_it_goes_on(self) -> None:
        self.assertEqual(self.wait_for("kill -s INT $PPID; sleep 0.1; exit 7"), 7)

    def test_a_program_that_dies_of_it_ends_the_launcher(self) -> None:
        with self.assertRaises(signals.EndedBySignal) as raised:
            self.wait_for("sleep 0.1; kill -s INT $PPID; kill -s INT $$")
        self.assertEqual(raised.exception.signal_number, signal.SIGINT)

    def test_a_program_killed_alone_gives_a_status(self) -> None:
        self.assertEqual(self.wait_for("kill -s TERM $$"), 128 + signal.SIGTERM)

    def test_another_signal_ends_the_wait(self) -> None:
        with self.assertRaises(signals.EndedBySignal) as raised:
            self.wait_for("sleep 0.1; kill -s HUP $PPID")
        self.assertEqual(raised.exception.signal_number, signal.SIGHUP)


if __name__ == "__main__":
    unittest.main()
