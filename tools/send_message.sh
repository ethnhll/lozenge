#!/bin/sh
# Lozenge - Semi-monthly text message sender via Google Voice
# send_message.sh - Sends the configured text message
#
# Usage:
#   send_message.sh [options]
#
# Options:
#   --quiet, -q     Suppress all output except errors
#   --dry-run, -n   Show what would be sent without actually sending
#   --verbose, -v   Show detailed output
#   --help, -h      Show this help message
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
LOZENGE_CONFIG_FILE="${LOZENGE_CONFIG_FILE:-$LOZENGE_CONFIG_DIR/config.sh}"
LOZENGE_MESSAGE_FILE="${LOZENGE_MESSAGE_FILE:-$LOZENGE_CONFIG_DIR/message.txt}"
LOZENGE_LOG_FILE="${LOZENGE_LOG_FILE:-$LOZENGE_CACHE_DIR/send.log}"

# Load user configuration
if [ -f "$LOZENGE_CONFIG_FILE" ]; then
  # shellcheck source=/dev/null
  . "$LOZENGE_CONFIG_FILE"
fi

# ============================================================================
# Parse Arguments
# ============================================================================

QUIET=0
DRY_RUN=0
VERBOSE=0

while [ $# -gt 0 ]; do
  case "$1" in
    --quiet|-q)
      QUIET=1
      shift
      ;;
    --dry-run|-n)
      DRY_RUN=1
      shift
      ;;
    --verbose|-v)
      VERBOSE=1
      shift
      ;;
    --help|-h)
      head -n 14 "$0" | tail -n 11
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

# ============================================================================
# Logging Functions
# ============================================================================

log_info() {
  if [ "$QUIET" -eq 0 ]; then
    echo "[lozenge] $*"
  fi
}

log_verbose() {
  if [ "$VERBOSE" -eq 1 ]; then
    echo "[lozenge] $*"
  fi
}

log_error() {
  echo "[lozenge] ERROR: $*" >&2
}

log_to_file() {
  timestamp=$(date '+%Y-%m-%d %H:%M:%S')
  echo "[$timestamp] $*" >> "$LOZENGE_LOG_FILE"
}

# ============================================================================
# Validation Functions
# ============================================================================

validate_config() {
  errors=0

  # Check message file
  if [ ! -f "$LOZENGE_MESSAGE_FILE" ]; then
    log_error "Message file not found: $LOZENGE_MESSAGE_FILE"
    log_error "Run 'lozenge setup' to configure your message."
    errors=$((errors + 1))
  fi

  # Check recipient
  if [ -z "$LOZENGE_RECIPIENT" ]; then
    log_error "No recipient configured."
    log_error "Set LOZENGE_RECIPIENT in $LOZENGE_CONFIG_FILE"
    errors=$((errors + 1))
  fi

  # Check for gv_send.py script
  gv_send_script="$LOZENGE_DIR/lib/gv_send.py"
  if [ ! -f "$gv_send_script" ]; then
    log_error "gv_send.py not found: $gv_send_script"
    errors=$((errors + 1))
  fi

  return $errors
}

# ============================================================================
# Send Message
# ============================================================================

send_message() {
  recipient="$LOZENGE_RECIPIENT"
  message=$(cat "$LOZENGE_MESSAGE_FILE")

  if [ -z "$message" ]; then
    log_error "Message file is empty"
    return 1
  fi

  log_verbose "Recipient: $recipient"
  log_verbose "Message: $message"

  if [ "$DRY_RUN" -eq 1 ]; then
    log_info "DRY RUN - Would send:"
    log_info "  To: $recipient"
    log_info "  Message: $message"
    log_to_file "DRY RUN: Would send to $recipient"
    return 0
  fi

  log_info "Sending message to $recipient..."

  # Call the Python script (credentials are fetched from keychain by Python)
  gv_send_script="$LOZENGE_DIR/lib/gv_send.py"
  result=$(python3 "$gv_send_script" \
    --recipient "$recipient" \
    --message "$message" 2>&1) || true
  exit_code=$?

  if [ "$exit_code" -eq 0 ]; then
    log_info "Message sent successfully!"
    log_to_file "SUCCESS: Sent message to $recipient"
    return 0
  else
    # Check for specific error types based on exit code and message
    case "$exit_code" in
      2)
        log_error "Authentication failed - credentials may have expired."
        log_error "Run 'lozenge setup' to refresh your credentials."
        log_to_file "FAILED: Authentication error - $result"
        return 2
        ;;
      3)
        log_error "Rate limited by Google Voice. Try again later."
        log_to_file "FAILED: Rate limited - $result"
        return 3
        ;;
      4)
        log_error "Invalid phone number: $recipient"
        log_to_file "FAILED: Invalid recipient - $result"
        return 4
        ;;
      *)
        log_error "Failed to send message: $result"
        log_to_file "FAILED: $result"
        return 1
        ;;
    esac
  fi
}

# ============================================================================
# Main
# ============================================================================

main() {
  # Ensure cache directory exists
  [ -d "$LOZENGE_CACHE_DIR" ] || mkdir -p "$LOZENGE_CACHE_DIR"

  log_verbose "Lozenge send_message.sh starting..."
  log_verbose "Config dir: $LOZENGE_CONFIG_DIR"
  log_verbose "Cache dir: $LOZENGE_CACHE_DIR"

  # Validate configuration
  if ! validate_config; then
    return 1
  fi

  # Send the message
  send_message
  return $?
}

main "$@"
