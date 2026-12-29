#!/bin/bash
# Check the distribution binary without enumerating windows or starting capture.
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:-dist/RecRec.app}"
imports="$(nm -um "$app/Contents/MacOS/RecRec")"
if grep -Eq 'OBJC_CLASS_\$_(SCShareableContent|SCScreenshotManager) |_(CGRequestScreenCaptureAccess|CGPreflightScreenCaptureAccess) ' <<< "$imports"; then
    echo "RecRec still links a broad screen-access or screenshot entry point." >&2
    exit 1
fi
grep -q 'OBJC_CLASS_\$_SCContentSharingPicker ' <<< "$imports" || { echo 'Missing system picker' >&2; exit 1; }
plutil -extract NSScreenCaptureUsageDescription raw "$app/Contents/Info.plist" > /dev/null
echo 'Verified system picker and screen usage description.'
