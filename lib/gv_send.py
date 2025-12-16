#!/usr/bin/env python3
"""
Lozenge - Google Voice SMS sender helper

This module handles the actual sending of SMS messages via the Google Voice API
using the googlevoice package from PyPI.

Usage:
    python gv_send.py --recipient "+15551234567" --message "Hello"

Credentials are retrieved from the macOS Keychain (service: lozenge-gv).
To add credentials:
    security add-generic-password -s 'lozenge-gv' -a 'your@email.com' -w

Exit codes:
    0 - Success
    1 - General error
    2 - Authentication error (credentials expired/invalid)
    3 - Rate limit error
    4 - Invalid recipient
"""

import argparse
import subprocess
import sys

KEYCHAIN_SERVICE = "lozenge-gv"

# TODO: this should be using keyring (https://github.com/jaraco/keyring)
def get_keychain_credentials() -> dict:
    """Retrieve credentials from macOS Keychain."""
    try:
        # Get the account name (email)
        result = subprocess.run(
            ["security", "find-generic-password", "-s", KEYCHAIN_SERVICE],
            capture_output=True,
            text=True
        )
        if result.returncode != 0:
            print(f"Error: No credentials found in keychain for service '{KEYCHAIN_SERVICE}'", file=sys.stderr)
            print(f"Add credentials with: security add-generic-password -s '{KEYCHAIN_SERVICE}' -a 'your@email.com' -w", file=sys.stderr)
            sys.exit(2)

        # Parse the account name from output
        email = None
        for line in result.stdout.splitlines():
            if '"acct"' in line:
                # Extract value between quotes: "acct"<blob>="value"
                parts = line.split('=')
                if len(parts) >= 2:
                    email = parts[1].strip().strip('"')
                    break

        if not email:
            print("Error: Could not parse email from keychain", file=sys.stderr)
            sys.exit(2)

        # Get the password
        result = subprocess.run(
            ["security", "find-generic-password", "-s", KEYCHAIN_SERVICE, "-w"],
            capture_output=True,
            text=True
        )
        if result.returncode != 0:
            print("Error: Could not retrieve password from keychain", file=sys.stderr)
            sys.exit(2)

        password = result.stdout.strip()

        return {"email": email, "password": password}

    except FileNotFoundError:
        print("Error: 'security' command not found. This script requires macOS.", file=sys.stderr)
        sys.exit(1)


def normalize_phone_number(number: str) -> str:
    """Normalize phone number to a standard format."""
    # Remove common formatting characters
    cleaned = ''.join(c for c in number if c.isdigit() or c == '+')

    # Ensure it starts with country code for US numbers
    if cleaned.startswith('+'):
        return cleaned
    elif cleaned.startswith('1') and len(cleaned) == 11:
        return f'+{cleaned}'
    elif len(cleaned) == 10:
        return f'+1{cleaned}'
    else:
        return cleaned


def send_sms(creds: dict, recipient: str, message: str) -> bool:
    """
    Send an SMS message via Google Voice.

    Returns True on success, raises exception on failure.
    """
    # Normalize the recipient number
    recipient = normalize_phone_number(recipient)

    # Validate it looks like a phone number
    if not recipient.startswith('+') or len(recipient) < 10:
        print(f"Error: invalid recipient number: {recipient}", file=sys.stderr)
        sys.exit(4)

    try:
        from googlevoice import Voice
        voice = Voice()
        voice.login(email=creds['email'], passwd=creds['password'])
        voice.send_sms(recipient, message)
        return True
    except ImportError:
        print("Error: googlevoice package not installed.", file=sys.stderr)
        print("Install it with: pip install googlevoice", file=sys.stderr)
        sys.exit(1)
    except Exception as e:
        error_str = str(e).lower()
        if 'auth' in error_str or '401' in error_str or 'password' in error_str:
            print(f"Error: authentication failed - {e}", file=sys.stderr)
            sys.exit(2)
        elif 'rate' in error_str or '429' in error_str:
            print(f"Error: rate limit - {e}", file=sys.stderr)
            sys.exit(3)
        elif 'invalid' in error_str and 'number' in error_str:
            print(f"Error: invalid number - {e}", file=sys.stderr)
            sys.exit(4)
        raise



def main():
    parser = argparse.ArgumentParser(
        description='Send SMS via Google Voice',
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=__doc__
    )
    parser.add_argument(
        '--recipient', '-r',
        required=True,
        help='Phone number to send to (e.g., +15551234567)'
    )
    parser.add_argument(
        '--message', '-m',
        required=True,
        help='Message text to send'
    )
    parser.add_argument(
        '--verbose', '-v',
        action='store_true',
        help='Enable verbose output'
    )

    args = parser.parse_args()

    if args.verbose:
        print("Loading credentials from keychain...")

    creds = get_keychain_credentials()

    if args.verbose:
        print(f"Sending to: {args.recipient}")
        print(f"Message: {args.message[:50]}{'...' if len(args.message) > 50 else ''}")

    try:
        send_sms(creds, args.recipient, args.message)
        print("Message sent successfully")
        sys.exit(0)
    except Exception as e:
        print(f"Error: Failed to send message: {e}", file=sys.stderr)
        sys.exit(1)


if __name__ == '__main__':
    main()
    # TODO: we need to include a build pattern that brings in the googlevoice dependency in (but doesnt install to system python path)
