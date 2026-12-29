"""devjail's subcommands: which module runs each, and the exit status.

`devjail --help` says what each command does (command_line.py), "The launcher"
in devjail/README.md how and why.

Files, outside any checkout, so no box can write them:
  ~/.config/devjail/settings.json      the settings (settings.py)
  ~/.local/state/devjail/checkouts     every checkout that has had a box
                                       (checkouts_list.py)
  ~/.local/state/devjail/exit-watch.log
                                       what the exit watch did for a launcher
                                       that ended during a shell, whose pane is
                                       gone (exit_watch.py)
"""

import argparse
import os

import paths
from command_line import parse_arguments
from errors import DevjailError


def main(command_arguments: list[str]) -> int:
    """Runs the launcher, and returns its exit status."""
    options = parse_arguments(command_arguments)
    if options.subcommand == "init":
        _print_host_shell_guard()
        return 0
    return _run_with_messages(options)


def _print_host_shell_guard() -> None:
    """Prints host-shell.bash, for the host's bash to evaluate."""
    with open(paths.guard_path()) as guard_file:
        print(guard_file.read(), end="")


def _run_with_messages(options: argparse.Namespace) -> int:
    """Runs any subcommand but init, and logs the error that ends it.

    The modules are imported in here, not at the top: every new host shell
    runs init, which has no use for them, and logging takes long to load.
    """
    import console
    import signals

    console.set_up_messages()
    _use_packaged_tools()
    try:
        exit_status = _run_subcommand(options)
    # OSError: what the system refuses, such as a settings file without read
    # permission or a program that isn't there. Its text names the file.
    except (DevjailError, OSError) as error:
        console.log.error("%s", error)
        exit_status = 1
    except signals.EndedBySignal as ending:
        signals.end_by_signal(ending.signal_number)
    # After a refusal too, which would go with the popup otherwise.
    if options.wait:
        import push

        push.wait_for_enter()
    return exit_status


def _use_packaged_tools() -> None:
    """Puts the package's own git, less and the like ahead on PATH.

    The package has them in a folder beside the modules (launcher.nix); from
    the checkout there's none, and the host's are used.
    """
    tools_folder = paths.tools_folder()
    if os.path.isdir(tools_folder):
        os.environ["PATH"] = f"{tools_folder}:{os.environ.get('PATH', os.defpath)}"


def _let_ctrl_c_end_the_launcher() -> None:
    """Ends the launcher on Ctrl+C like any program, without a traceback.

    At sudo's password question, for example. For the subcommands that have
    nothing to undo; entering a box has (signals.py).
    """
    import signal

    signal.signal(signal.SIGINT, signal.SIG_DFL)


def _run_subcommand(options: argparse.Namespace) -> int:
    """Runs the subcommand, or the box itself without one."""
    if options.subcommand is None:
        import signals
        import start

        signals.raise_on_signals()
        return start.enter_box(options.box_command)

    import push
    import tmux
    import upkeep

    _let_ctrl_c_end_the_launcher()
    match options.subcommand:
        case "lock":
            upkeep.lock_checkout(options.checkout)
        case "unlock":
            upkeep.unlock_checkout(options.checkout)
        case "remove":
            upkeep.remove_checkout(options.checkout, skip_question=options.yes)
        case "push":
            push.push_checkout(options.checkout, options.remote)
        case "popup":
            return tmux.open_push_popup(options.client, options.pane)
        case unknown_subcommand:
            raise AssertionError(f"{unknown_subcommand} runs nothing")
    return 0
