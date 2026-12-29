#!/bin/bash
# Run actual exports from the public bundle with a system-only PATH.
set -euo pipefail
cd "$(dirname "$0")/.."
contents="$1/Contents"
encoder="$contents/MacOS/ffmpeg"
cli="$contents/MacOS/recrec-cli"
sample="$contents/Resources/Sample"
probe="$PWD/.build/ffmpeg/arm64/release/ffprobe"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/RecRec-encode.XXXXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
export PATH=/usr/bin:/bin:/usr/sbin:/sbin

check_movie() {
    local file="$scratch/video.$1"
    "$cli" render "$sample" "$file" --height 720 --quality compact > /dev/null 2>"$scratch/render.log" ||
        { tail -c 1000 "$scratch/render.log" >&2; exit 1; }
    "$probe" -v error -show_entries stream=codec_name -of csv=p=0 "$file" > "$scratch/streams"
    grep -qx "$2" "$scratch/streams"
    grep -qx "$3" "$scratch/streams"
    echo "Verified $1 export with $2 and $3."
}

check_movie mp4 h264 aac
check_movie mov hevc aac
check_movie webm vp9 opus
# The same conversion used before local Whisper recognition.
"$encoder" -v error -nostdin -protocol_whitelist file -i "$scratch/video.mp4" \
    -map 0:a:0 -ar 16000 -ac 1 -c:a pcm_s16le "$scratch/audio.wav"
"$probe" -v error -show_entries stream=codec_name,sample_rate,channels \
    -of csv=p=0 "$scratch/audio.wav" | grep -qx 'pcm_s16le,16000,1'
echo "Verified Whisper audio conversion."
