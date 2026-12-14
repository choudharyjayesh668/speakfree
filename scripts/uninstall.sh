#!/bin/bash
# Stops SpeakFree, unregisters login items, removes the app bundle, and optionally removes user data.
# Idempotent: safe to run when SpeakFree is partially or not installed. Never runs as root.
set -uo pipefail

BUNDLE_ID="org.speakfree.app"
BUNDLE_NAME="SpeakFree.app"
SUPPORT_DIR="$HOME/Library/Application Support/SpeakFree"
PURGE_MODE="ask"

for arg in "$@"; do
    case "$arg" in
        --purge) PURGE_MODE="yes" ;;
        --keep-data) PURGE_MODE="no" ;;
        *)
            echo "Usage: uninstall.sh [--purge | --keep-data]" >&2
            exit 2
            ;;
    esac
done

if [ "$(uname -s)" != "Darwin" ]; then
    echo "SpeakFree only supports macOS. Nothing was removed." >&2
    exit 1
fi
if [ "$(id -u)" -eq 0 ]; then
    echo "Do not uninstall SpeakFree with sudo or as root. Run as the user who installed it." >&2
    exit 1
fi

echo "SpeakFree Uninstaller"

# Unregister SMAppService login item using the installed bundle before removing it.
for app_path in "$HOME/Applications/$BUNDLE_NAME" "/Applications/$BUNDLE_NAME"; do
    if [ -x "$app_path/Contents/MacOS/SpeakFree" ]; then
        "$app_path/Contents/MacOS/SpeakFree" --unregister-login >/dev/null 2>&1 || true
    fi
done

# Quit SpeakFree cleanly, then stop any remaining SpeakFree background process.
if pgrep -x SpeakFree >/dev/null 2>&1; then
    osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
    for _ in $(seq 1 30); do
        pgrep -x SpeakFree >/dev/null 2>&1 || break
        sleep 0.1
    done
    if pgrep -x SpeakFree >/dev/null 2>&1; then
        pkill -x SpeakFree >/dev/null 2>&1 || true
        sleep 0.5
    fi
fi

# Unload and remove any SpeakFree LaunchAgents if present.
DOMAIN="gui/$(id -u)"
for plist in "$HOME/Library/LaunchAgents/org.speakfree.app.plist" "$HOME/Library/LaunchAgents"/local.speakfree.*.plist; do
    [ -e "$plist" ] || continue
    label="$(basename "$plist" .plist)"
    launchctl bootout "$DOMAIN/$label" >/dev/null 2>&1 || true
    rm -f "$plist"
done

for app_path in "$HOME/Applications/$BUNDLE_NAME" "/Applications/$BUNDLE_NAME"; do
    if [ -e "$app_path" ]; then
        rm -rf "$app_path" || {
            echo "Could not remove $app_path. Check permissions and remove it manually." >&2
            exit 1
        }
        echo "Removed $app_path"
    fi
done

rm -f "$SUPPORT_DIR/instance.lock"

REMOVE_DATA=false
if [ "$PURGE_MODE" = "yes" ]; then
    REMOVE_DATA=true
elif [ "$PURGE_MODE" = "ask" ] && [ -t 0 ]; then
    printf "Also remove saved SpeakFree settings, transcription history, and Gemini Keychain key? [y/N] "
    read -r answer || answer=""
    case "$answer" in
        [yY]|[yY][eE][sS]) REMOVE_DATA=true ;;
    esac
fi

if [ "$REMOVE_DATA" = true ]; then
    defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
    rm -f "$SUPPORT_DIR/history.json"
    if [ -d "$SUPPORT_DIR" ]; then
        # Preserve legacy 0.1.0 Models directory unless empty; never delete unrelated files.
        rmdir "$SUPPORT_DIR" >/dev/null 2>&1 || true
    fi
    security delete-generic-password -s "org.speakfree.app.gemini" -a "api-key" >/dev/null 2>&1 || true
    echo "Removed saved SpeakFree settings, local history, and Gemini Keychain credential."
else
    echo "Kept saved settings, local history, Keychain credentials, and any existing data."
fi

echo
echo "SpeakFree has been stopped and removed."
echo "If you installed the CLI via npm or Bun, remove it separately with:"
echo "  npm uninstall -g speakfree"
echo "  bun remove -g speakfree"
