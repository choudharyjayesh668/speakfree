#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
profile="${SPEAKFREE_BUILD_PROFILE:-release}"
identity="${SPEAKFREE_SIGN_IDENTITY:--}"

swift build -c "$profile" --product SpeakFree
binary_dir="$(swift build -c "$profile" --show-bin-path)"
mkdir -p "$root/build"
staging="$(mktemp -d "$root/build/speakfree-app.XXXXXX")"
installed=false
cleanup() {
    if [[ "$installed" == true || ! -e "$staging/previous.app" ]]; then
        rm -rf "$staging"
    fi
}
trap cleanup EXIT
app="$staging/SpeakFree.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
install -m 644 scripts/Info.plist "$app/Contents/Info.plist"
install -m 755 "$binary_dir/SpeakFree" "$app/Contents/MacOS/"
install -m 644 LICENSE "$app/Contents/Resources/LICENSE"
"$root/scripts/generate-icon.sh" "$root/Logo.png" "$app/Contents/Resources/SpeakFree.icns"
install -m 644 "$root/Logo.png" "$app/Contents/Resources/Logo.png"

if [[ -n "${SPEAKFREE_UPDATES_URL:-}" ]]; then
    /usr/libexec/PlistBuddy -c "Add :SpeakFreeUpdatesURL string $SPEAKFREE_UPDATES_URL" "$app/Contents/Info.plist"
fi

options=()
if [[ "$identity" != - ]]; then options=(--options runtime --timestamp); fi
codesign --force --sign "$identity" ${options[@]+"${options[@]}"} --entitlements scripts/entitlements.plist "$app"
codesign --verify --deep --strict "$app"

destination="$root/build/SpeakFree.app"
if [[ ! -d "$destination" ]] || ! /usr/bin/diff -qr "$app" "$destination" >/dev/null; then
    # Use the same advisory lock as the app while replacing the bundle.
    /usr/bin/perl - "$HOME/Library/Application Support/SpeakFree" "$app" "$destination" "$staging/previous.app" <<'PERL'
use strict;
use warnings;
use Fcntl qw(O_CREAT O_RDWR O_NOFOLLOW LOCK_EX LOCK_NB);
use File::Path qw(make_path);

my ($support, $source, $destination, $backup) = @ARGV;
make_path($support, { mode => 0700 }) unless -d $support;
sysopen(my $lock, "$support/instance.lock", O_CREAT | O_RDWR | O_NOFOLLOW, 0600)
    or die "Could not open the SpeakFree instance lock: $!\n";
flock($lock, LOCK_EX | LOCK_NB)
    or die "Quit SpeakFree before replacing the local app bundle.\n";

if (-e $destination) {
    rename($destination, $backup) or die "Could not stage the previous SpeakFree build: $!\n";
}
unless (rename($source, $destination)) {
    my $error = "$!";
    if (-e $backup && !rename($backup, $destination)) {
        die "Could not restore the previous build. It is at $backup\n";
    }
    die "Could not install the rebuilt SpeakFree app: $error\n";
}
PERL
    installed=true
fi
touch "$destination"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$destination" >/dev/null 2>&1 || true
printf '%s\n' "$destination"
