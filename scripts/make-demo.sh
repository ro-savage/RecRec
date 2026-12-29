#!/bin/bash
# Build the editable tutorial without capturing devices or downloading assets.
set -euo pipefail
cd "$(dirname "$0")/.."
target="${1:-dist/Sample}"
if [[ -f "$target/project.json" ]]; then
    echo "Keeping the existing project in $target"
    exit 0
fi
if [[ -e "$target" ]]; then
    echo "Choose a new project folder. $target already exists." >&2
    exit 1
fi
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
ffmpeg="${RECREC_DEMO_FFMPEG:-$PWD/dist/RecRec.app/Contents/MacOS/ffmpeg}"
if [[ ! -x "$ffmpeg" ]]; then
    ffmpeg="$(command -v ffmpeg)" || { echo 'Build RecRec first or install FFmpeg.' >&2; exit 1; }
fi
mkdir -p "$(dirname "$target")"
work="$(mktemp -d "${TMPDIR:-/tmp}/recrec-demo.XXXXXX")"
trap 'rm -rf "$work"' EXIT
swiftc -parse-as-library -O -module-cache-path "${CLANG_MODULE_CACHE_PATH:-$work/cache}" \
    Sources/RecCore/Project.swift scripts/make-demo.swift -o "$work/generate"
"$work/generate" "$work/Sample" "$ffmpeg"
mv "$work/Sample" "$target"
echo "Created $target"
