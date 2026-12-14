#!/bin/bash
# Installs SpeakFree into ~/Applications from a prebuilt app bundle or verified release artifact.
# Idempotent: safe to run again. Never runs as root and never replaces a running bundle without quitting it first.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUNDLE_ID="org.speakfree.app"
BUNDLE_NAME="SpeakFree.app"
DEST="$HOME/Applications"
TARGET="$DEST/$BUNDLE_NAME"
MIN_MACOS=13

fail() {
    echo "SpeakFree installer: $1" >&2
    exit 1
}

if [ "$(uname -s)" != "Darwin" ]; then
    fail "SpeakFree supports macOS only."
fi
if [ "$(id -u)" -eq 0 ]; then
    fail "Do not run this installer with sudo or as root. Run it as your normal macOS user."
fi

MACOS_VERSION="$(sw_vers -productVersion)"
MACOS_MAJOR="${MACOS_VERSION%%.*}"
if [ -z "$MACOS_MAJOR" ] || [ "$MACOS_MAJOR" -lt "$MIN_MACOS" ]; then
    fail "macOS $MIN_MACOS.0 or later is required (found macOS $MACOS_VERSION)."
fi

if [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = "1" ]; then
    ARCH_KEY="darwin-arm64"
    NATIVE_ARCH="arm64"
else
    MACHINE_ARCH="$(uname -m)"
    if [ "$MACHINE_ARCH" = "x86_64" ]; then
        ARCH_KEY="darwin-x64"
        NATIVE_ARCH="x86_64"
    else
        fail "Unsupported Mac architecture: $MACHINE_ARCH."
    fi
fi

echo "SpeakFree Installer"
echo "  System: macOS $MACOS_VERSION ($NATIVE_ARCH)"
echo "  Target: $TARGET"
echo

STAGING="$(mktemp -d "${TMPDIR:-/tmp}/speakfree-install.XXXXXX")"
KEEP_BACKUP=false
cleanup() {
    if [ "$KEEP_BACKUP" = false ]; then
        rm -rf "$STAGING"
    fi
}
trap cleanup EXIT

SOURCE_APP=""
FROM_RELEASE=false

if [ -n "${SPEAKFREE_FROM:-}" ]; then
    SOURCE_APP="$SPEAKFREE_FROM"
elif [ -d "$ROOT/$BUNDLE_NAME" ]; then
    SOURCE_APP="$ROOT/$BUNDLE_NAME"
elif [ -d "$ROOT/build/$BUNDLE_NAME" ]; then
    SOURCE_APP="$ROOT/build/$BUNDLE_NAME"
elif [ -f "$ROOT/distribution/artifacts.json" ]; then
    ARTIFACT_URL="$(plutil -extract "$ARCH_KEY.url" raw -o - "$ROOT/distribution/artifacts.json" 2>/dev/null || true)"
    ARTIFACT_BYTES="$(plutil -extract "$ARCH_KEY.bytes" raw -o - "$ROOT/distribution/artifacts.json" 2>/dev/null || true)"
    ARTIFACT_SHA256="$(plutil -extract "$ARCH_KEY.sha256" raw -o - "$ROOT/distribution/artifacts.json" 2>/dev/null || true)"
    if [ -n "$ARTIFACT_URL" ] && [ -n "$ARTIFACT_BYTES" ] && [ -n "$ARTIFACT_SHA256" ]; then
        case "$ARTIFACT_URL" in
            https://*) ;;
            *) fail "Release artifact URL must use HTTPS." ;;
        esac
        echo "Downloading verified SpeakFree release for $ARCH_KEY..."
        ARCHIVE="$STAGING/SpeakFree.zip"
        curl -fsSL --proto '=https' --tlsv1.2 -o "$ARCHIVE" "$ARTIFACT_URL" \
            || fail "Could not download the SpeakFree release archive."
        ACTUAL_BYTES="$(wc -c < "$ARCHIVE" | tr -d ' ')"
        ACTUAL_SHA256="$(shasum -a 256 "$ARCHIVE" | awk '{print $1}')"
        if [ "$ACTUAL_BYTES" != "$ARTIFACT_BYTES" ] || [ "$ACTUAL_SHA256" != "$ARTIFACT_SHA256" ]; then
            fail "Release archive integrity verification failed."
        fi
        mkdir -p "$STAGING/unpacked"
        ditto -x -k "$ARCHIVE" "$STAGING/unpacked"
        SOURCE_APP="$STAGING/unpacked/$BUNDLE_NAME"
        FROM_RELEASE=true
    fi
fi

if [ -z "$SOURCE_APP" ]; then
    if [ -x "$ROOT/scripts/build-app.sh" ] && command -v swift >/dev/null 2>&1; then
        echo "No prebuilt SpeakFree.app found; building locally with Swift..."
        /bin/bash "$ROOT/scripts/build-app.sh"
        SOURCE_APP="$ROOT/build/$BUNDLE_NAME"
    else
        fail "No prebuilt SpeakFree.app or verified release artifact for $ARCH_KEY was found."
    fi
fi

[ -d "$SOURCE_APP" ] || fail "Expected an application bundle at $SOURCE_APP."

PLIST="$SOURCE_APP/Contents/Info.plist"
[ -f "$PLIST" ] || fail "Missing Info.plist in $SOURCE_APP."
FOUND_ID="$(plutil -extract CFBundleIdentifier raw -o - "$PLIST" 2>/dev/null || true)"
FOUND_EXEC="$(plutil -extract CFBundleExecutable raw -o - "$PLIST" 2>/dev/null || true)"
FOUND_VER="$(plutil -extract CFBundleShortVersionString raw -o - "$PLIST" 2>/dev/null || echo "0.2.0")"
if [ "$FOUND_ID" != "$BUNDLE_ID" ] || [ "$FOUND_EXEC" != "SpeakFree" ]; then
    fail "Unexpected bundle identity at $SOURCE_APP."
fi

EXEC_PATH="$SOURCE_APP/Contents/MacOS/SpeakFree"
[ -x "$EXEC_PATH" ] || fail "Missing executable in $SOURCE_APP."
lipo "$EXEC_PATH" -verify_arch "$NATIVE_ARCH" || fail "The app binary does not support $NATIVE_ARCH."
codesign --verify --deep --strict -R "=identifier \"$BUNDLE_ID\"" "$SOURCE_APP" \
    || fail "Code signature verification failed for $SOURCE_APP."

STAGED_APP="$STAGING/$BUNDLE_NAME"
ditto "$SOURCE_APP" "$STAGED_APP"
if [ "$FROM_RELEASE" = true ]; then
    xattr -w com.apple.quarantine "0081;$(printf '%x' "$(date +%s)");SpeakFree;" "$STAGED_APP" 2>/dev/null || true
    if [ -x /usr/bin/syspolicy_check ]; then
        /usr/bin/syspolicy_check distribution "$STAGED_APP" || fail "macOS distribution policy check failed."
    else
        /usr/sbin/spctl --assess --type exec "$STAGED_APP" || fail "Gatekeeper assessment failed."
    fi
fi

echo "Checking for running SpeakFree instances..."
if pgrep -x SpeakFree >/dev/null 2>&1; then
    osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
    for _ in $(seq 1 50); do
        pgrep -x SpeakFree >/dev/null 2>&1 || break
        sleep 0.1
    done
    if pgrep -x SpeakFree >/dev/null 2>&1; then
        fail "SpeakFree is still running. Quit SpeakFree from the menu bar or Dock, then run the installer again."
    fi
fi

# Keep installation paths consistent by cleaning any duplicate copy in /Applications when writable.
if [ -e "/Applications/$BUNDLE_NAME" ]; then
    if rm -rf "/Applications/$BUNDLE_NAME" 2>/dev/null; then
        echo "Removed duplicate copy at /Applications/$BUNDLE_NAME to avoid Accessibility conflicts."
    else
        echo "Warning: /Applications/$BUNDLE_NAME exists and could not be removed. Remove it manually to avoid duplicate permission entries." >&2
    fi
fi

mkdir -p "$DEST"
BACKUP="$STAGING/Previous SpeakFree.app"
HAS_PREVIOUS=false
if [ -e "$TARGET" ]; then
    mv "$TARGET" "$BACKUP" || fail "Could not replace existing $TARGET."
    HAS_PREVIOUS=true
fi

if ! mv "$STAGED_APP" "$TARGET"; then
    if [ "$HAS_PREVIOUS" = true ] && [ -e "$BACKUP" ]; then
        if ! mv "$BACKUP" "$TARGET"; then
            KEEP_BACKUP=true
            fail "Installation failed and the previous app was left at $BACKUP."
        fi
    fi
    fail "Could not install SpeakFree to $TARGET."
fi

echo "Installed SpeakFree $FOUND_VER to $TARGET"
touch "$TARGET"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$TARGET" >/dev/null 2>&1 || true
echo "Launching SpeakFree..."
open "$TARGET"

echo
echo "Next steps inside SpeakFree:"
echo "  1. Gemini API key: Open Settings → Gemini, paste your Google AI Studio key, save, and click Test Connection."
echo "  2. Permissions:    Open Settings → Privacy to grant Microphone and Accessibility access."
echo "  3. Dictate:        Focus any text field in any app and hold the Fn key."
