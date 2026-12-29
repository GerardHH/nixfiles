"""devjail's command line: its subcommands, their arguments and their help."""

import argparse
from textwrap import dedent

CHECKOUT_HELP = "the checkout's folder; by default the one around the current directory"


def parse_arguments(command_arguments: list[str]) -> argparse.Namespace:
    """The subcommand, None for the box itself, and its arguments.

    Wrong usage ends the launcher here, with the usage and status 2.
    """
    parser = _build_parser()
    if command_arguments[:1] == ["--"]:
        return _parse_box_command(parser, command_arguments[1:])
    parser.set_defaults(box_command=[], wait=False)
    return parser.parse_args(command_arguments)


def _parse_box_command(
    parser: argparse.ArgumentParser, box_command: list[str]
) -> argparse.Namespace:
    """What comes after a first --: a command for the box, taken as it is.

    Not by argparse, which drops the -- and would then read `lock` in
    `devjail -- lock` as devjail's own subcommand.
    """
    if not box_command:
        parser.error("-- needs a command to run in the box")
    return argparse.Namespace(subcommand=None, box_command=box_command, wait=False)


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="devjail",
        usage=dedent(
            """\
            devjail [--help]
                   devjail -- <command> [argument ...]
                   devjail <subcommand> [--help] [argument ...]"""
        ),
        description=dedent(
            """\
            Starts the box of the project around the current directory, or joins it when
            it runs already, and opens a login shell in it. To run on the host, in a git
            checkout.

            The checkout is mounted at the same path in the box, and the shell starts in
            the current directory. A second devjail in the same checkout (another tmux
            pane) joins the same box. The box stops when its last devjail shell exits, or
            its pane closes; what it added to /nix goes with it, its home volume stays.

            -- <command> [argument ...] runs the command in the box instead of a shell, in
            a login shell's environment (the profile's PATH) and the current directory,
            joining the box or starting it as above. It counts as a devjail shell: the box
            doesn't stop under it, and stops when it's the last out. It gets a terminal
            only when stdin and stdout are both one, so a script can pipe into it and read
            its output.
            """
        ),
        epilog=dedent(
            """\
            exit status:
              That of the shell in the box, or of the command after --; 1 when the
              launcher refuses or fails before that, 2 on wrong usage.

            environment:
              DEVJAIL_NIX_IMAGE  goes before the settings' nixImage, to try another profile
            """
        ),
        formatter_class=argparse.RawDescriptionHelpFormatter,
        allow_abbrev=False,
    )
    # prog, as argparse would otherwise begin each subcommand's usage with all
    # of devjail's.
    subcommands = parser.add_subparsers(
        dest="subcommand", metavar="<subcommand>", title="subcommands", prog="devjail"
    )

    def add_subcommand(
        name: str, summary: str, description: str
    ) -> argparse.ArgumentParser:
        """Adds a subcommand, with its description's indentation taken off.

        Its options must be spelled out: --y isn't --yes.
        """
        return subcommands.add_parser(
            name,
            help=summary,
            description=dedent(description),
            formatter_class=argparse.RawDescriptionHelpFormatter,
            allow_abbrev=False,
        )

    lock = add_subcommand(
        "lock",
        "make .git/config immutable",
        """\
        Makes the checkout's .git/config immutable (sudo chattr +i), which devjail
        needs before it starts a box there.
        """,
    )
    lock.add_argument("checkout", nargs="?", default="", help=CHECKOUT_HELP)

    unlock = add_subcommand(
        "unlock",
        "make it writable again",
        """\
        Takes the immutable flag off .git/config again (sudo chattr -i), for a change
        to it on the host, such as `git remote add`. Refused while the checkout's box
        runs, as the box could then write the config too. devjail starts no box there
        until the next lock.
        """,
    )
    unlock.add_argument("checkout", nargs="?", default="", help=CHECKOUT_HELP)

    remove = add_subcommand(
        "remove",
        "delete a checkout and its box's home volume",
        """\
        Deletes a checkout that has had a box, after showing what it holds and asking:
        takes the immutable flag off, removes the box's home volume, the folder, and
        the checkout's line in the list of checkouts. A checkout that is half removed
        already (only its immutable .git/config left) works too. Refused while the
        checkout's box runs.
        """,
    )
    remove.add_argument(
        "--yes",
        action="store_true",
        help="don't ask, for a script without a terminal to answer from; what would "
        "be lost is still shown, and the refusals stay",
    )
    remove.add_argument(
        "checkout", help="the checkout's folder; never the current one by default"
    )

    init = add_subcommand(
        "init",
        "print the guard for git in the host's shell",
        """\
        Prints the guard for the host's bash, for ~/.bashrc to run after the prompt's
        own setup:

          eval "$(devjail init bash)"

        In a checkout that has had a box, it keeps git from finding a repository the
        box planted there, from going into submodules and from running hooks
        (host-shell.bash says how).
        """,
    )
    # bash only: the guard hooks PROMPT_COMMAND.
    init.add_argument("shell", choices=["bash"], help="the host's shell")

    push = add_subcommand(
        "push",
        "push the checkout's branch from the host",
        """\
        Fetches, shows the commits the checkout's branch would push, and pushes them
        on the answer p, on the host with the user's keys. The branch is the one
        checked out. A branch rewritten by an amend or a rebase also shows what the
        remote's branch loses, and is pushed only on P (a force push, with a lease),
        with a warning on the remote's default branch. Never into submodules, without
        hooks, and without Git LFS (refused for now).
        """,
    )
    push.add_argument(
        "--remote",
        metavar="<name>",
        default="",
        help="the remote; by default origin, or the only one in .git/config",
    )
    push.add_argument("checkout", nargs="?", default="", help=CHECKOUT_HELP)

    # Only for the popup, which would close on the last words: left out of the
    # help.
    push.add_argument("--wait", action="store_true", help=argparse.SUPPRESS)

    popup = add_subcommand(
        "popup",
        "open devjail push in a tmux popup",
        """\
        For a key in the host's tmux, e.g.

          bind -n M-g run-shell -b 'devjail popup "#{client_name}" "#{pane_id}"'

        In a pane where devjail runs a box, opens a popup with devjail push for that
        box's checkout; elsewhere says there's none.
        """,
    )
    popup.add_argument("client", help="the tmux client to open it on")
    popup.add_argument("pane", help="the tmux pane the key was pressed in")
    return parser
