#!/bin/bash
# Double-click in Finder to stop SpeakFree, remove its login item, and uninstall it.
cd "$(dirname "$0")" || exit 1

/bin/bash "scripts/uninstall.sh"
status=$?

echo
echo "You can close this window."
exit "$status"
