#!/bin/bash
# Called only with a freshly staged public build. Never copy the whole dist folder.
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:-}"
[[ "$app" == "$PWD"/.build/packaging.*/RecRec.app ]] || { echo "Use ./scripts/build.sh --dmg" >&2; exit 1; }
contents="$app/Contents"
if [[ -f "$contents/Resources/DriveClient.json" || ! -x "$contents/MacOS/recrec-cli" ||
      ! -x "$contents/MacOS/ffmpeg" || ! -f "$contents/Resources/FFmpeg/NOTICE.txt" ]] ||
   [[ -n "$(find "$app" \( -name '*.json' ! -name project.json -o -name '*.bin' -o -name 'narration-*.m4a' -o -type l \) -print -quit)" ]]; then
    echo "Unexpected files in the public bundle." >&2
    exit 1
fi
for program in "$contents"/MacOS/*; do
    if LC_ALL=C grep -aEq '/Users/|/private/var/folders/|GOCSPX-[A-Za-z0-9_-]{12,}' "$program"; then
        echo "Personal build path or Google credential detected. Rebuild from a clean checkout." >&2
        exit 1
    fi
    if otool -L "$program" | tail -n +2 | grep -Ev '^[[:space:]]+(/usr/lib/|/System/Library/|@rpath/libswift)'; then
        echo "Unexpected dynamic dependency." >&2
        exit 1
    fi
done
arch="$(uname -m)"
version="$(plutil -extract CFBundleShortVersionString raw "$contents/Info.plist")"
stage="$(dirname "$app")"
volume="$stage/volume"
image="RecRec-$arch.dmg"
mkdir "$volume"
ditto --noextattr --norsrc --noqtn "$app" "$volume/RecRec.app"
ln -s /Applications "$volume/Applications"
cp Resources/Install.txt "$volume/Read Me.txt"
codesign --verify --deep --strict "$volume/RecRec.app"
hdiutil create -quiet -volname "RecRec $version" -srcfolder "$volume" -fs HFS+ -format UDZO "$stage/$image"
hdiutil verify -quiet "$stage/$image"
mv "$stage/$image" "dist/$image"
(cd dist && shasum -a 256 "$image" > "$image.sha256")
(cd dist && shasum -a 256 RecRec-FFmpeg-source.tar.gz > RecRec-FFmpeg-source.tar.gz.sha256)
echo "Ready: $PWD/dist/$image"
