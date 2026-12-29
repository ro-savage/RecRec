#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

configuration="${CONFIGURATION:-release}"
identity="${RECREC_SIGN_IDENTITY:--}"
drive_config="${RECREC_GOOGLE_CLIENT_FILE:-}"
unset RECREC_GOOGLE_CLIENT_FILE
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
install -m 755 "$bin/recrec-cli" dist/recrec-cli
swift scripts/icon.swift .build/RecRec.iconset
iconutil --convert icns --output "$resources/RecRec.icns" .build/RecRec.iconset

# Package runtimes, never the optional model weights.
if [[ ! -x .build/whisper/whisper-cli ]]; then
    ./scripts/prepare-whisper.sh
fi
install -m 755 .build/whisper/whisper-cli "$mac/whisper-cli"
cp .build/whisper/*.txt "$resources/"
codesign --force --sign "$identity" "$mac/whisper-cli"

# The separate Core ML helper has a newer deployment target than the editor.
if [[ "$(uname -m)" == arm64 ]]; then
    scratch="$PWD/.build/ParakeetHelper"
    swift build -c release --package-path Tools/Parakeet --scratch-path "$scratch" \
        --disable-automatic-resolution --product recrec-parakeet
    install -m 755 "$scratch/release/recrec-parakeet" "$mac/recrec-parakeet"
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
codesign --force --sign "$identity" "$app"
codesign --verify --strict --deep "$app"
./scripts/check-picker.sh "$app"
if [[ -e dist/RecRec.app ]]; then
    mv dist/RecRec.app "$stage/previous.app"
fi
mv "$app" dist/RecRec.app
if [[ -x scripts/make-demo.sh && ! -f dist/Sample/project.json ]]; then
    ./scripts/make-demo.sh
fi
if ! command -v ffmpeg >/dev/null; then
    echo "Install FFmpeg for video export and Whisper transcription (brew install ffmpeg)."
fi
echo "Ready: $PWD/dist/RecRec.app"
