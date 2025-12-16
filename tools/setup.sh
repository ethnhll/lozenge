#!/bin/sh
# Lozenge - Semi-monthly text message sender via Google Voice
# setup.sh - Interactive setup and configuration
#
# Usage:
#   setup.sh [command]
#
# Commands:
#   credentials   Configure Google Voice credentials
#   message       Configure the message to send
#   recipient     Configure the recipient phone number
#   schedule      Configure send frequency
#   test          Send a test message
#   status        Show current configuration status
#   (default)     Run full interactive setup
#
# POSIX-compatible shell script

set -e

# Get script directory (POSIX-compatible)
get_script_dir() {
  script_path="$1"
  # Resolve symlinks
  while [ -L "$script_path" ]; do
    script_dir="$(cd -P "$(dirname "$script_path")" && pwd)"
    script_path="$(readlink "$script_path")"
    case "$script_path" in
      /*) ;;
      *) script_path="$script_dir/$script_path" ;;
    esac
  done
  cd -P "$(dirname "$script_path")" && pwd
}

# ============================================================================
# Configuration
# ============================================================================

SCRIPT_DIR="$(get_script_dir "$0")"
LOZENGE_DIR="${LOZENGE_DIR:-$(dirname "$SCRIPT_DIR")}"
LOZENGE_CACHE_DIR="${LOZENGE_CACHE_DIR:-$HOME/.cache/lozenge}"
LOZENGE_CONFIG_DIR="${LOZENGE_CONFIG_DIR:-$HOME/.config/lozenge}"
LOZENGE_CREDENTIALS_FILE="${LOZENGE_CREDENTIALS_FILE:-$LOZENGE_CONFIG_DIR/credentials.json}"
LOZENGE_CONFIG_FILE="${LOZENGE_CONFIG_FILE:-$LOZENGE_CONFIG_DIR/config.sh}"
LOZENGE_MESSAGE_FILE="${LOZENGE_MESSAGE_FILE:-$LOZENGE_CONFIG_DIR/message.txt}"

# ============================================================================
# Utility Functions
# ============================================================================

print_header() {
  echo ""
  echo "=========================================="
  echo "  Lozenge Setup - $1"
  echo "=========================================="
  echo ""
}

ensure_dirs() {
  [ -d "$LOZENGE_CONFIG_DIR" ] || mkdir -p "$LOZENGE_CONFIG_DIR"
  [ -d "$LOZENGE_CACHE_DIR" ] || mkdir -p "$LOZENGE_CACHE_DIR"

  # Set restrictive permissions on config dir (contains credentials)
  chmod 700 "$LOZENGE_CONFIG_DIR"
}

# Read password without echoing (POSIX-compatible)
read_password() {
  prompt="$1"
  printf "%s" "$prompt"

  # Try to disable echo
  stty_orig=$(stty -g 2>/dev/null) || true
  stty -echo 2>/dev/null || true

  read -r password

  # Restore terminal
  stty "$stty_orig" 2>/dev/null || true
  echo ""

  # Return via variable (can't use stdout)
  REPLY_PASSWORD="$password"
}

# ============================================================================
# Setup Commands
# ============================================================================

setup_credentials() {
  print_header "Google Voice Credentials"

  echo "Lozenge needs your Google Voice credentials to send messages."
  echo "These will be stored securely in: $LOZENGE_CREDENTIALS_FILE"
  echo ""
  echo "NOTE: If you have 2FA enabled, you may need to use an App Password."
  echo "      See: https://myaccount.google.com/apppasswords"
  echo ""

  # Check for existing credentials
  if [ -f "$LOZENGE_CREDENTIALS_FILE" ]; then
    echo "Existing credentials found."
    printf "Overwrite? [y/N]: "
    read -r response
    case "$response" in
      [yY]|[yY][eE][sS]) ;;
      *)
        echo "Keeping existing credentials."
        return 0
        ;;
    esac
  fi

  printf "Google Voice email: "
  read -r email

  read_password "Password (or App Password): "
  password="$REPLY_PASSWORD"

  # Optional: expiry date for reminder
  echo ""
  echo "Optional: Set a credential expiry reminder date."
  echo "Format: YYYY-MM-DD (leave blank to skip)"
  printf "Expiry date: "
  read -r expiry

  # Get current timestamp
  created=$(date -u +%Y-%m-%dT%H:%M:%SZ)

  # Build JSON
  if [ -n "$expiry" ]; then
    cat > "$LOZENGE_CREDENTIALS_FILE" <<EOF
{
  "email": "$email",
  "password": "$password",
  "expiry": "${expiry}T00:00:00Z",
  "created": "$created"
}
EOF
  else
    cat > "$LOZENGE_CREDENTIALS_FILE" <<EOF
{
  "email": "$email",
  "password": "$password",
  "created": "$created"
}
EOF
  fi

  # Write credentials with restrictive permissions
  chmod 600 "$LOZENGE_CREDENTIALS_FILE"

  echo ""
  echo "Credentials saved to: $LOZENGE_CREDENTIALS_FILE"
}

setup_recipient() {
  print_header "Recipient Configuration"

  echo "Enter the phone number to send messages to."
  echo "Format: +1XXXXXXXXXX or (XXX) XXX-XXXX"
  echo ""

  # Show current value if set
  if [ -f "$LOZENGE_CONFIG_FILE" ]; then
    # shellcheck source=/dev/null
    . "$LOZENGE_CONFIG_FILE"
    if [ -n "$LOZENGE_RECIPIENT" ]; then
      echo "Current recipient: $LOZENGE_RECIPIENT"
    fi
  fi

  printf "Recipient phone number: "
  read -r recipient

  # Normalize the number for validation
  normalized=$(printf "%s" "$recipient" | tr -cd '0-9+')

  # Simple validation check
  case "$normalized" in
    +1[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]|1[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]|[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9])
      # Valid format
      ;;
    *)
      echo "Warning: Phone number format may not be valid."
      printf "Continue anyway? [y/N]: "
      read -r response
      case "$response" in
        [yY]|[yY][eE][sS]) ;;
        *) return 1 ;;
      esac
      ;;
  esac

  # Update config file
  update_config "LOZENGE_RECIPIENT" "$recipient"
  echo "Recipient saved."
}

setup_message() {
  print_header "Message Configuration"

  echo "Enter the message you want to send."
  echo "This will be saved to: $LOZENGE_MESSAGE_FILE"
  echo ""

  # Show current message if exists
  if [ -f "$LOZENGE_MESSAGE_FILE" ]; then
    echo "Current message:"
    echo "---"
    cat "$LOZENGE_MESSAGE_FILE"
    echo ""
    echo "---"
    echo ""
  fi

  echo "Enter your message (press Ctrl+D when done):"
  echo "---"

  message=$(cat)

  if [ -z "$message" ]; then
    echo "No message entered. Keeping existing message."
    return 0
  fi

  printf "%s" "$message" > "$LOZENGE_MESSAGE_FILE"
  chmod 600 "$LOZENGE_MESSAGE_FILE"

  echo "---"
  echo "Message saved."
}

setup_schedule() {
  print_header "Schedule Configuration"

  echo "Configure how often messages should be sent."
  echo "Default: 15 days (semi-monthly)"
  echo ""

  # Show current value
  if [ -f "$LOZENGE_CONFIG_FILE" ]; then
    # shellcheck source=/dev/null
    . "$LOZENGE_CONFIG_FILE"
    echo "Current interval: ${LOZENGE_SEND_DAYS:-15} days"
    echo "Current mode: ${LOZENGE_SEND_MODE:-prompt}"
  fi

  echo ""
  printf "Days between sends [15]: "
  read -r days
  days="${days:-15}"

  echo ""
  echo "Send mode options:"
  echo "  prompt   - Ask before sending (default)"
  echo "  auto     - Send automatically"
  echo "  reminder - Just show a reminder"
  echo "  disabled - Don't send"
  echo ""
  printf "Send mode [prompt]: "
  read -r mode
  mode="${mode:-prompt}"

  update_config "LOZENGE_SEND_DAYS" "$days"
  update_config "LOZENGE_SEND_MODE" "$mode"

  echo ""
  echo "Schedule saved: Every $days days in '$mode' mode."
}

update_config() {
  key="$1"
  value="$2"

  # Create config file if it doesn't exist
  if [ ! -f "$LOZENGE_CONFIG_FILE" ]; then
    cat > "$LOZENGE_CONFIG_FILE" <<'EOF'
#!/bin/sh
# Lozenge configuration file
# This file is sourced by lozenge scripts

EOF
    chmod 600 "$LOZENGE_CONFIG_FILE"
  fi

  # Check if key already exists
  if grep -q "^${key}=" "$LOZENGE_CONFIG_FILE" 2>/dev/null; then
    # Update existing key (using sed for portability)
    tmp_file=$(mktemp)
    sed "s|^${key}=.*|${key}=\"${value}\"|" "$LOZENGE_CONFIG_FILE" > "$tmp_file"
    mv "$tmp_file" "$LOZENGE_CONFIG_FILE"
    chmod 600 "$LOZENGE_CONFIG_FILE"
  else
    # Add new key
    echo "${key}=\"${value}\"" >> "$LOZENGE_CONFIG_FILE"
  fi
}

test_send() {
  print_header "Test Message"

  echo "This will send a test message to verify your configuration."
  echo ""

  # Validate config first
  show_status

  echo ""
  printf "Send test message now? [y/N]: "
  read -r response

  case "$response" in
    [yY]|[yY][eE][sS])
      echo ""
      "$LOZENGE_DIR/tools/send_message.sh" --verbose
      ;;
    *)
      echo "Test cancelled."
      ;;
  esac
}

show_status() {
  print_header "Configuration Status"

  status_ok=1

  # Load config
  if [ -f "$LOZENGE_CONFIG_FILE" ]; then
    # shellcheck source=/dev/null
    . "$LOZENGE_CONFIG_FILE"
  fi

  # Credentials
  if [ -f "$LOZENGE_CREDENTIALS_FILE" ]; then
    cred_status="OK"
    # Check if expired
    if command -v python3 >/dev/null 2>&1; then
      expiry_check=$(python3 -c "
import json
from datetime import datetime
try:
    with open('$LOZENGE_CREDENTIALS_FILE') as f:
        c = json.load(f)
    if 'expiry' in c:
        e = datetime.fromisoformat(c['expiry'].replace('Z', '+00:00'))
        if e < datetime.now(e.tzinfo):
            print('EXPIRED')
        else:
            print('expires {}'.format(e.date()))
    else:
        print('OK')
except: print('ERROR')
" 2>/dev/null)
      cred_status="$expiry_check"
    fi
    echo "  Credentials:  $cred_status"
    case "$cred_status" in
      EXPIRED|ERROR) status_ok=0 ;;
    esac
  else
    echo "  Credentials:  NOT CONFIGURED"
    status_ok=0
  fi

  # Recipient
  if [ -n "$LOZENGE_RECIPIENT" ]; then
    echo "  Recipient:    $LOZENGE_RECIPIENT"
  else
    echo "  Recipient:    NOT CONFIGURED"
    status_ok=0
  fi

  # Message
  if [ -f "$LOZENGE_MESSAGE_FILE" ] && [ -s "$LOZENGE_MESSAGE_FILE" ]; then
    msg_preview=$(head -c 40 "$LOZENGE_MESSAGE_FILE" | tr '\n' ' ')
    echo "  Message:      \"${msg_preview}...\""
  else
    echo "  Message:      NOT CONFIGURED"
    status_ok=0
  fi

  # Schedule
  echo "  Interval:     ${LOZENGE_SEND_DAYS:-15} days"
  echo "  Mode:         ${LOZENGE_SEND_MODE:-prompt}"

  # Last send
  if [ -f "$LOZENGE_CACHE_DIR/.lozenge-state" ]; then
    # shellcheck source=/dev/null
    . "$LOZENGE_CACHE_DIR/.lozenge-state"
    echo "  Last sent:    ${LAST_SEND_TIME:-never} (${LAST_SEND_STATUS:-unknown})"
  else
    echo "  Last sent:    never"
  fi

  echo ""
  if [ "$status_ok" -eq 1 ]; then
    echo "Status: Ready to send"
    return 0
  else
    echo "Status: Configuration incomplete"
    return 1
  fi
}

full_setup() {
  print_header "Full Setup"

  echo "Welcome to Lozenge!"
  echo ""
  echo "This wizard will help you configure scheduled text messages"
  echo "via Google Voice."
  echo ""
  printf "Press Enter to continue..."
  read -r dummy

  ensure_dirs
  setup_credentials
  setup_recipient
  setup_message
  setup_schedule

  echo ""
  show_status

  echo ""
  echo "Setup complete!"
  echo ""
  echo "To enable automatic checking, add this to your .profile:"
  echo ""
  echo "  # Lozenge - scheduled text messages"
  echo "  [ -f \"$LOZENGE_DIR/tools/check_for_send.sh\" ] && \\"
  echo "    \"$LOZENGE_DIR/tools/check_for_send.sh\""
  echo ""
  echo "Or add a crontab entry:"
  echo ""
  echo "  0 9 * * * $LOZENGE_DIR/tools/check_for_send.sh"
  echo ""
}

# ============================================================================
# Main
# ============================================================================

main() {
  ensure_dirs

  command="${1:-}"

  case "$command" in
    credentials|creds)
      setup_credentials
      ;;
    recipient)
      setup_recipient
      ;;
    message|msg)
      setup_message
      ;;
    schedule)
      setup_schedule
      ;;
    test)
      test_send
      ;;
    status)
      show_status
      ;;
    help|--help|-h)
      head -n 16 "$0" | tail -n 13
      ;;
    "")
      full_setup
      ;;
    *)
      echo "Unknown command: $command" >&2
      echo "Run '$0 help' for usage." >&2
      exit 1
      ;;
  esac
}

main "$@"
