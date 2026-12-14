#!/bin/bash
# Double-click in Finder to install and launch SpeakFree.
cd "$(dirname "$0")" || exit 1

/bin/bash "scripts/install.sh"
status=$?

echo
if [ "$status" -eq 0 ]; then
    echo "SpeakFree is ready. To uninstall later, double-click 'Uninstall SpeakFree.command'."
else
    echo "SpeakFree installation did not complete (exit code $status)."
fi
echo
echo "You can close this window."
exit "$status"
