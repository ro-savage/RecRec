#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

configuration="${CONFIGURATION:-release}"
identity="${RECREC_SIGN_IDENTITY:--}"
drive_config="${RECREC_GOOGLE_CLIENT_FILE:-}"
unset RECREC_GOOGLE_CLIENT_FILE
case "${1:-}" in
    "") ;;
    --dmg)
        [[ "$(uname -m)" == arm64 ]] || { echo 'Build the public DMG on Apple silicon.' >&2; exit 1; }
        if [[ -n "$drive_config" || "$configuration" != release ]]; then
            echo "Public DMGs require a release build without a Google client." >&2
            exit 1
        fi
        ;;
    *) echo "Usage: ./scripts/build.sh [--dmg]" >&2; exit 1 ;;
esac
swift build -c "$configuration"
bin="$(swift build -c "$configuration" --show-bin-path)"
mkdir -p dist .build/RecRec.iconset
stage="$(mktemp -d "$PWD/.build/packaging.XXXXXX")"
app="$stage/RecRec.app"
mac="$app/Contents/MacOS"
resources="$app/Contents/Resources"
mkdir -p "$mac" "$resources"
cp Resources/Info.plist "$app/Contents/"
cp LICENSE "$resources/RecRec-LICENSE.txt"
cp Resources/EDITING.md "$resources/"
cp Resources/EDITING.md dist/EDITING.md
plutil -lint "$app/Contents/Info.plist"
install -m 755 "$bin/RecRec" "$mac/RecRec"
if [[ "${1:-}" == --dmg ]]; then xcrun strip -S "$mac/RecRec"; fi
install -m 755 "$bin/recrec-cli" dist/recrec-cli
swift scripts/icon.swift .build/RecRec.iconset
iconutil --convert icns --output "$resources/RecRec.icns" .build/RecRec.iconset

# Package runtimes, never the optional model weights.
if [[ ! -x .build/whisper/whisper-cli ]] || LC_ALL=C grep -aq '/Users/' .build/whisper/whisper-cli; then
    ./scripts/prepare-whisper.sh
fi
install -m 755 .build/whisper/whisper-cli "$mac/whisper-cli"
cp .build/whisper/{OpenAI-Whisper-LICENSE,Whisper-Dependencies,whisper.cpp-LICENSE}.txt "$resources/"
codesign --force --sign "$identity" "$mac/whisper-cli"

# Ship a standalone command, with no Homebrew dylibs. The matching source
# archive is a separate release download and never part of the installed app.
if [[ "$(uname -m)" == arm64 ]]; then
    ./scripts/ffmpeg/build.sh
    encoder="$PWD/.build/ffmpeg/arm64/release"
    install -m 755 "$encoder/ffmpeg" "$mac/ffmpeg"
    mkdir -p "$resources/FFmpeg"
    cp "$encoder/licenses/"* "$resources/FFmpeg/"
    codesign --force --sign "$identity" "$mac/ffmpeg"
    "$mac/ffmpeg" -version > /dev/null
    cp "$encoder/RecRec-FFmpeg-source.tar.gz" dist/
fi

# The separate Core ML helper has a newer deployment target than the editor.
if [[ "$(uname -m)" == arm64 ]]; then
    scratch="$PWD/.build/ParakeetHelper"
    swift build -c release --package-path Tools/Parakeet --scratch-path "$scratch" \
        --disable-automatic-resolution --product recrec-parakeet
    install -m 755 "$scratch/release/recrec-parakeet" "$mac/recrec-parakeet"
    if [[ "${1:-}" == --dmg ]]; then xcrun strip -S "$mac/recrec-parakeet"; fi
    codesign --force --sign "$identity" "$mac/recrec-parakeet"
    notices="$resources/Parakeet"
    mkdir -p "$notices"
    cp Resources/Parakeet/*.txt "$notices/"
    for project in AnySpeechRecognizer swift-huggingface EventSource swift-crypto swift-asn1 swift-argument-parser; do
        for notice in "$scratch/checkouts/$project"/{LICENSE,NOTICE}*; do
            if [[ -f "$notice" ]]; then
                cp "$notice" "$notices/$project-$(basename "$notice")"
            fi
        done
    done
fi

if [[ -n "$drive_config" ]]; then
    RECREC_GOOGLE_CLIENT_FILE="$drive_config" swift scripts/configure-drive.swift "$resources"
fi
if [[ "${1:-}" == --dmg ]]; then
    # Build the demo from source. Nothing in a user's dist folder belongs in a release.
    RECREC_DEMO_NO_VOICE=1 RECREC_DEMO_FFMPEG="$mac/ffmpeg" ./scripts/make-demo.sh "$resources/Sample"
    install -m 755 "$bin/recrec-cli" "$mac/recrec-cli"
    xcrun strip -S "$mac/recrec-cli"
    codesign --force --sign "$identity" "$mac/recrec-cli"
    "$mac/recrec-cli" validate "$resources/Sample"
    ./scripts/check-encoder.sh "$app"
fi
codesign --force --sign "$identity" "$app"
codesign --verify --strict --deep "$app"
./scripts/check-picker.sh "$app"
if [[ "${1:-}" == --dmg ]]; then
    ./scripts/make-dmg.sh "$app"
    exit 0
fi
if [[ -e dist/RecRec.app ]]; then
    mv dist/RecRec.app "$stage/previous.app"
fi
mv "$app" dist/RecRec.app
if [[ -x scripts/make-demo.sh && ! -f dist/Sample/project.json ]]; then
    ./scripts/make-demo.sh
fi
echo "Ready: $PWD/dist/RecRec.app"
