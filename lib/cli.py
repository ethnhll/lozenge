#!/usr/bin/env python3
"""
Lozenge CLI - Command-line interface for the Lozenge SMS sender.

This module handles argument parsing and command routing.
"""

import argparse
import os
import subprocess
import sys

VERSION = "1.0.0"


def get_lozenge_dir() -> str:
    """Get the base lozenge directory."""
    if "LOZENGE_DIR" in os.environ:
        return os.environ["LOZENGE_DIR"]
    # Default to parent of lib/ directory
    return os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def run_tool(tool_name: str, args: list[str] = None) -> int:
    """Run a shell tool script and return its exit code."""
    lozenge_dir = get_lozenge_dir()
    tool_path = os.path.join(lozenge_dir, "tools", tool_name)

    cmd = [tool_path] + (args or [])
    env = os.environ.copy()
    env["LOZENGE_DIR"] = lozenge_dir

    result = subprocess.run(cmd, env=env)
    return result.returncode


def cmd_setup(args: argparse.Namespace) -> int:
    """Handle the setup command."""
    tool_args = []
    if args.subcommand:
        tool_args.append(args.subcommand)
    return run_tool("setup.sh", tool_args)


def cmd_send(args: argparse.Namespace) -> int:
    """Handle the send command."""
    tool_args = []
    if args.quiet:
        tool_args.append("--quiet")
    if args.dry_run:
        tool_args.append("--dry-run")
    if args.verbose:
        tool_args.append("--verbose")
    return run_tool("send_message.sh", tool_args)


def cmd_check(args: argparse.Namespace) -> int:
    """Handle the check command."""
    return run_tool("check_for_send.sh")


def cmd_status(args: argparse.Namespace) -> int:
    """Handle the status command."""
    return run_tool("setup.sh", ["status"])


def cmd_test(args: argparse.Namespace) -> int:
    """Handle the test command."""
    return run_tool("setup.sh", ["test"])


def create_parser() -> argparse.ArgumentParser:
    """Create and configure the argument parser."""
    # Parent parser for shared options (like --verbose)
    parent_parser = argparse.ArgumentParser(add_help=False)
    parent_parser.add_argument(
        "--verbose", "-V",
        action="store_true",
        help="Show detailed output"
    )

    parser = argparse.ArgumentParser(
        prog="lozenge",
        description="Semi-monthly text message sender via Google Voice. "
                    "Ensures the Google Voice account and phone number stay active.",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""\
environment variables:
  LOZENGE_DIR          Base directory for lozenge (default: script location)
  LOZENGE_CONFIG_DIR   Config directory (default: ~/.config/lozenge)
  LOZENGE_CACHE_DIR    Cache directory (default: ~/.cache/lozenge)
  LOZENGE_SEND_DAYS    Days between sends (default: 15)
  LOZENGE_SEND_MODE    Send mode: prompt|auto|reminder|disabled (default: prompt)

examples:
  lozenge setup              Run interactive setup
  lozenge setup credentials  Configure just credentials
  lozenge send               Send message now
  lozenge send --dry-run     Preview what would be sent
  lozenge check              Check and prompt if it's time to send
  lozenge status             Show configuration status
"""
    )

    parser.add_argument(
        "--version", "-v",
        action="version",
        version=f"lozenge {VERSION}"
    )

    subparsers = parser.add_subparsers(
        title="commands",
        dest="command",
        metavar="<command>"
    )

    # setup command
    setup_parser = subparsers.add_parser(
        "setup",
        parents=[parent_parser],
        help="Configure lozenge (credentials, message, recipient, schedule)"
    )
    setup_parser.add_argument(
        "subcommand",
        nargs="?",
        choices=["credentials", "message", "recipient", "schedule"],
        help="Specific setup task (default: full interactive setup)"
    )
    setup_parser.set_defaults(func=cmd_setup)

    # send command
    send_parser = subparsers.add_parser(
        "send",
        parents=[parent_parser],
        help="Send the configured message now"
    )
    send_parser.add_argument(
        "--quiet", "-q",
        action="store_true",
        help="Suppress all output except errors"
    )
    send_parser.add_argument(
        "--dry-run", "-n",
        action="store_true",
        help="Show what would be sent without actually sending"
    )
    send_parser.set_defaults(func=cmd_send)

    # check command
    check_parser = subparsers.add_parser(
        "check",
        parents=[parent_parser],
        help="Check if it's time to send and prompt/send accordingly"
    )
    check_parser.set_defaults(func=cmd_check)

    # status command
    status_parser = subparsers.add_parser(
        "status",
        parents=[parent_parser],
        help="Show current configuration and state"
    )
    status_parser.set_defaults(func=cmd_status)

    # test command
    test_parser = subparsers.add_parser(
        "test",
        parents=[parent_parser],
        help="Send a test message"
    )
    test_parser.set_defaults(func=cmd_test)

    return parser


def main(argv: list[str] = None) -> int:
    """Main entry point."""
    parser = create_parser()
    args = parser.parse_args(argv)

    if args.command is None:
        parser.print_help()
        return 0

    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
