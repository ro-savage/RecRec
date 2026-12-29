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
command -v ffmpeg >/dev/null || { echo 'Install FFmpeg with brew install ffmpeg.' >&2; exit 1; }
mkdir -p "$(dirname "$target")"
work="$(mktemp -d "${TMPDIR:-/tmp}/recrec-demo.XXXXXX")"
trap 'rm -rf "$work"' EXIT
swiftc -parse-as-library -O -module-cache-path "${CLANG_MODULE_CACHE_PATH:-$work/cache}" \
    Sources/RecCore/Project.swift scripts/make-demo.swift -o "$work/generate"
"$work/generate" "$work/Sample" "$(command -v ffmpeg)"
mv "$work/Sample" "$target"
echo "Created $target"
