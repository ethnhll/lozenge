#!/bin/sh
# Lozenge - Semi-monthly text message sender via Google Voice
# check_for_send.sh - Checks if it's time to send the scheduled message
#
# Inspired by oh-my-zsh's check_for_upgrade.sh
# POSIX-compatible shell script

set -e

# Prevent sourcing this script (best effort for POSIX)
case "$0" in
  (*zsh|*ksh|*dash|*bash|*sh)
    echo "This script should not be sourced." >&2
    return 0 2>/dev/null
    ;;
esac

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

# Configuration
SCRIPT_DIR="$(get_script_dir "$0")"
LOZENGE_DIR="${LOZENGE_DIR:-$(dirname "$SCRIPT_DIR")}"
LOZENGE_CACHE_DIR="${LOZENGE_CACHE_DIR:-$HOME/.cache/lozenge}"
LOZENGE_CONFIG_DIR="${LOZENGE_CONFIG_DIR:-$HOME/.config/lozenge}"
LOZENGE_CREDENTIALS_FILE="${LOZENGE_CREDENTIALS_FILE:-$LOZENGE_CONFIG_DIR/credentials.json}"
LOZENGE_CONFIG_FILE="${LOZENGE_CONFIG_FILE:-$LOZENGE_CONFIG_DIR/config.sh}"
LOZENGE_STATE_FILE="${LOZENGE_CACHE_DIR}/.state"

# Semi-monthly = approximately 15 days (configurable)
LOZENGE_SEND_DAYS="${LOZENGE_SEND_DAYS:-15}"

# Send mode: prompt (default), auto, reminder, disabled
LOZENGE_SEND_MODE="${LOZENGE_SEND_MODE:-prompt}"

# Ensure cache directory exists
[ -d "$LOZENGE_CACHE_DIR" ] || mkdir -p "$LOZENGE_CACHE_DIR"


# Load user configuration if it exists
if [ -f "$LOZENGE_CONFIG_FILE" ]; then
  while IFS='=' read -r key value; do
    # Skip comments and empty lines
    case "$key" in
      '#'*|'') continue ;;
    esac
    # Only allow specific variables (whitelist)
    case "$key" in
      LOZENGE_SEND_DAYS|LOZENGE_SEND_MODE|LOZENGE_STATE_FILE)
        export "$key=$value"
        ;;
    esac
  done < "$LOZENGE_CONFIG_FILE"
fi

# ============================================================================
# Utility Functions
# ============================================================================

# Calculate current epoch as days since unix epoch
current_epoch() {
  echo $(( $(date +%s) / 60 / 60 / 24 ))
}

# Update the state file with last send timestamp
update_state_file() {
  last_send="$1"
  status="${2:-success}"

  # Calculate timestamp from epoch days
  timestamp_secs=$((last_send * 60 * 60 * 24))

  # Try GNU date first, then BSD date
  if date -d "@$timestamp_secs" '+%Y-%m-%d %H:%M:%S' >/dev/null 2>&1; then
    send_time=$(date -d "@$timestamp_secs" '+%Y-%m-%d %H:%M:%S')
  elif date -r "$timestamp_secs" '+%Y-%m-%d %H:%M:%S' >/dev/null 2>&1; then
    send_time=$(date -r "$timestamp_secs" '+%Y-%m-%d %H:%M:%S')
  else
    send_time="unknown"
  fi

  cat > "$LOZENGE_STATE_FILE" <<EOF
LAST_SEND_EPOCH=${last_send}
LAST_SEND_STATUS=${status}
LAST_SEND_TIME=${send_time}
EOF
}

# Check if credentials file exists and is valid
check_credentials() {
  if [ ! -f "$LOZENGE_CREDENTIALS_FILE" ]; then
    echo "[lozenge] ERROR: Credentials file not found: $LOZENGE_CREDENTIALS_FILE" >&2
    echo "[lozenge] Run 'lozenge setup' to configure your Google Voice credentials." >&2
    return 1
  fi

  # Check if credentials file is readable
  if [ ! -r "$LOZENGE_CREDENTIALS_FILE" ]; then
    echo "[lozenge] ERROR: Cannot read credentials file: $LOZENGE_CREDENTIALS_FILE" >&2
    return 1
  fi

  # Basic JSON validation (check if it's valid JSON with required fields)
  if command -v python3 >/dev/null 2>&1; then
    validation_result=$(python3 -c "
import json
import sys
try:
    with open('$LOZENGE_CREDENTIALS_FILE', 'r') as f:
        creds = json.load(f)
    if 'email' not in creds or 'password' not in creds:
        print('missing_fields')
        sys.exit(1)
    # Check for expiry if present
    if 'expiry' in creds:
        from datetime import datetime
        expiry = datetime.fromisoformat(creds['expiry'].replace('Z', '+00:00'))
        if expiry < datetime.now(expiry.tzinfo):
            print('expired')
            sys.exit(1)
    print('valid')
except json.JSONDecodeError:
    print('invalid_json')
    sys.exit(1)
except Exception as e:
    print('error:{}'.format(e))
    sys.exit(1)
" 2>&1)

    case "$validation_result" in
      valid)
        return 0
        ;;
      missing_fields)
        echo "[lozenge] ERROR: Credentials file missing required fields (email, password)" >&2
        echo "[lozenge] Run 'lozenge setup' to reconfigure your credentials." >&2
        return 1
        ;;
      expired)
        echo "[lozenge] WARNING: Credentials have expired!" >&2
        echo "[lozenge] Run 'lozenge setup' to refresh your credentials." >&2
        return 1
        ;;
      invalid_json)
        echo "[lozenge] ERROR: Credentials file is not valid JSON" >&2
        return 1
        ;;
      *)
        echo "[lozenge] ERROR: Failed to validate credentials: $validation_result" >&2
        return 1
        ;;
    esac
  fi

  return 0
}

# Check if user is currently typing (to avoid interrupting)
has_typed_input() {
  # Don't interrupt if stdin is not a terminal
  [ -t 0 ] || return 1

  # Save terminal settings
  saved_settings=$(stty -g 2>/dev/null) || return 1

  # Temporarily set non-canonical mode
  stty -icanon min 0 time 0 2>/dev/null || return 1

  # Check if there's input waiting
  input=$(dd bs=1 count=1 2>/dev/null)

  # Restore terminal settings
  stty "$saved_settings" 2>/dev/null

  # Return whether there was input
  [ -n "$input" ]
}

# Get file modification time in seconds (cross-platform)
get_file_mtime() {
  file="$1"
  # Try GNU stat first, then BSD stat
  if stat -c %Y "$file" 2>/dev/null; then
    return 0
  elif stat -f %m "$file" 2>/dev/null; then
    return 0
  else
    echo 0
  fi
}

# ============================================================================
# Main Logic
# ============================================================================

handle_send() {
  send_mode="$LOZENGE_SEND_MODE"
  epoch_target="$LOZENGE_SEND_DAYS"

  # Create lock to prevent concurrent execution
  lock_dir="$LOZENGE_CACHE_DIR/.lozenge.lock"
  if ! mkdir "$lock_dir" 2>/dev/null; then
    # Check if lock is stale (older than 1 hour, 60*60=3600)
    if [ -d "$lock_dir" ]; then
      current_secs=$(date +%s)
      lock_mtime=$(get_file_mtime "$lock_dir")
      lock_age=$((current_secs - lock_mtime))
      if [ "$lock_age" -gt 3600 ]; then
        rmdir "$lock_dir" 2>/dev/null
        mkdir "$lock_dir" 2>/dev/null || return 0
      else
        return 0
      fi
    fi
  fi
  # Ensure lock is removed on exit
  trap 'rmdir "$lock_dir" 2>/dev/null' EXIT INT TERM

  # Check if sending is disabled
  if [ "$send_mode" = "disabled" ]; then
    return 0
  fi

  # Check credentials before proceeding
  if ! check_credentials; then
    rmdir "$lock_dir" 2>/dev/null
    return 1
  fi

  # Read last send epoch from state file
  last_send_epoch=0
  if [ -f "$LOZENGE_STATE_FILE" ]; then
    . "$LOZENGE_STATE_FILE" 2>/dev/null || true
    last_send_epoch="${LAST_SEND_EPOCH:-0}"
  fi

  current=$(current_epoch)
  days_since_last=$((current - last_send_epoch))

  # Check if it's time to send
  if [ "$days_since_last" -lt "$epoch_target" ]; then
    rmdir "$lock_dir" 2>/dev/null
    return 0
  fi

  case "$send_mode" in
    auto)
      # Silent auto-send
      echo "[lozenge] Auto-sending scheduled message..."
      if "$LOZENGE_DIR/tools/send_message.sh" --quiet; then
        update_state_file "$current" "success"
      else
        update_state_file "$last_send_epoch" "failed"
        echo "[lozenge] Failed to send message. Will retry next time." >&2
      fi
      ;;

    reminder)
      # Just remind the user
      echo "[lozenge] It's time to send your scheduled message!"
      echo "[lozenge] Run '$LOZENGE_DIR/tools/send_message.sh' to send now."
      ;;

    prompt)
      # Don't prompt if user is typing
      if has_typed_input; then
        rmdir "$lock_dir" 2>/dev/null
        return 0
      fi

      echo ""
      echo "[lozenge] It's time to send your scheduled text message."
      echo "[lozenge] Last sent: ${LAST_SEND_TIME:-never}"
      echo "[lozenge] Days since last send: $days_since_last"
      echo ""

      # Show message preview
      if [ -f "$LOZENGE_CONFIG_DIR/message.txt" ]; then
        echo "[lozenge] Message preview:"
        echo "  To: ${LOZENGE_RECIPIENT:-<not configured>}"
        printf "  Message: "
        head -c 50 "$LOZENGE_CONFIG_DIR/message.txt"
        echo "..."
        echo ""
      fi

      printf "[lozenge] Send message now? [Y/n]: "
      read -r response

      case "$response" in
        [nN]|[nN][oO])
          echo "[lozenge] Message sending postponed. Will ask again tomorrow."
          # Update epoch to current minus (target - 1) so we ask again tomorrow
          update_state_file "$((current - epoch_target + 1))" "postponed"
          ;;
        *)
          echo "[lozenge] Sending message..."
          if "$LOZENGE_DIR/tools/send_message.sh"; then
            update_state_file "$current" "success"
            echo "[lozenge] Message sent successfully!"
          else
            echo "[lozenge] Failed to send message." >&2
            update_state_file "$last_send_epoch" "failed"
          fi
          ;;
      esac
      ;;
  esac

  rmdir "$lock_dir" 2>/dev/null
}

# Run the main handler
handle_send
