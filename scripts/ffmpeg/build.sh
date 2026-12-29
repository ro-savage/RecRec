#!/bin/bash
# This script also runs from the matching source kit on each GitHub release.
set -euo pipefail
cd "$(dirname "$0")/../.."
[[ "$(uname -s)-$(uname -m)" == Darwin-arm64 ]] || { echo 'Build on an Apple silicon Mac.' >&2; exit 1; }

# Only these named source files and build instructions can enter a source kit.
files=(scripts/ffmpeg/{build,common,x264,x265,vpx-opus,encode}.sh scripts/ffmpeg/{README,NOTICE}.txt)
fingerprint="$(shasum -a 256 "${files[@]}" LICENSE | shasum -a 256 | cut -d ' ' -f1)"
base="$PWD/.build/ffmpeg"
cache="$base/arm64/release"
mkdir -p "$base/sources"
if [[ -f "$cache/fingerprint" && "$(<"$cache/fingerprint")" == "$fingerprint" &&
      -x "$cache/ffmpeg" && -x "$cache/ffprobe" ]] &&
      (cd "$cache" && shasum -a 256 -c checksums >/dev/null 2>&1); then
    echo 'Verified cached FFmpeg and matching source kit.'
    exit 0
fi

# Codec makefiles do not support whitespace in all their build paths.
scratch="$(mktemp -d /private/tmp/RecRecFFmpeg.XXXXXXXX)"
trap 'rm -rf -- "$scratch"' EXIT
source scripts/ffmpeg/common.sh
if [[ ! -x "$cmake" ]] || ! command -v pkg-config >/dev/null; then
    echo 'Building FFmpeg requires CMake and pkg-config (brew install cmake pkgconf).' >&2
    exit 1
fi
echo 'Building FFmpeg and four static codec libraries. The first build takes a few minutes.'
source scripts/ffmpeg/x264.sh
source scripts/ffmpeg/x265.sh
source scripts/ffmpeg/vpx-opus.sh
source scripts/ffmpeg/encode.sh
cp scripts/ffmpeg/NOTICE.txt "$licenses/"
if otool -L "$out/ffmpeg" | tail -n +2 | grep -Ev '^[[:space:]]+(/usr/lib/|/System/Library/)'; then
    echo 'Unexpected FFmpeg dependency.' >&2
    exit 1
fi
"$out/ffmpeg" -L > "$scratch/ffmpeg-license.txt" 2>&1
grep -q 'GNU General Public License' "$scratch/ffmpeg-license.txt"

# Publish unmodified upstream tarballs plus every script used to compile them.
kit="$scratch/RecRec-FFmpeg-source"
mkdir -p "$kit/scripts/ffmpeg" "$kit/vendor-archives"
cp LICENSE "$kit/"
cp "${files[@]}" "$kit/scripts/ffmpeg/"
cp scripts/ffmpeg/README.txt "$kit/"
cp "${archives[@]}" "$kit/vendor-archives/"
COPYFILE_DISABLE=1 tar --no-mac-metadata --no-xattrs --no-acls --uid 0 --gid 0 --uname root --gname wheel \
    -czf "$out/RecRec-FFmpeg-source.tar.gz" -C "$scratch" RecRec-FFmpeg-source
(cd "$out" && shasum -a 256 ffmpeg ffprobe licenses/* RecRec-FFmpeg-source.tar.gz > checksums)
echo "$fingerprint" > "$out/fingerprint"
mkdir -p "$cache"
cp -R "$out/." "$cache/"
echo 'FFmpeg and corresponding sources are ready.'
