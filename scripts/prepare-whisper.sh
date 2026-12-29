#!/bin/bash
# Build the local inference executable only. Model weights are opt-in in RecRec.
set -euo pipefail
cd "$(dirname "$0")/.."

cache="$PWD/.build/whisper-cache"
out="$PWD/.build/whisper"
mkdir -p "$cache" "$out"

verified() {
    [[ -f "$1" ]] && [[ "$(shasum -a 256 "$1" | awk '{print $1}')" = "$2" ]]
}

fetch() {
    local url="$1" file="$2" checksum="$3"
    if verified "$file" "$checksum"; then return; fi
    echo "Downloading $(basename "$file")"
    curl --fail --silent --show-error --location --proto '=https' --retry 3 \
        --connect-timeout 20 --output "$file.part" "$url"
    if ! verified "$file.part" "$checksum"; then
        echo "SHA-256 mismatch for $file" >&2
        exit 1
    fi
    mv -f "$file.part" "$file"
}

# Use the local developer tool if installed, or unpack the official CMake
# command-line tool under .build. Verify before extracting either archive.
if command -v cmake >/dev/null; then
    cmake_bin="$(command -v cmake)"
else
    package=cmake-4.5.2-macos-universal
    fetch "https://github.com/Kitware/CMake/releases/download/v4.5.2/$package.tar.gz" \
        "$cache/$package.tar.gz" 55d0cc30ab949dfa074a84cce5b90b45554ed035e032cd6470bc8dae09e86778
    contents="$package/CMake.app/Contents"
    tar -xzf "$cache/$package.tar.gz" -C "$cache" "$contents/bin/cmake" "$contents/share/cmake-4.5/Modules"
    cmake_bin="$cache/$contents/bin/cmake"
fi

version=1.9.6
source_dir="$cache/whisper.cpp-$version"
build_dir="$cache/build-$version-$(uname -m)"
fetch "https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/v$version" \
    "$cache/whisper-$version.tar.gz" 7ab15dc88022d2425ad94dcffd8abbf1b6d7018089b4e48d6b40780738e0b445
tar -xzf "$cache/whisper-$version.tar.gz" -C "$cache"

export GIT_CEILING_DIRECTORIES="$cache"
"$cmake_bin" -S "$source_dir" -B "$build_dir" \
    "-DCMAKE_C_FLAGS=-ffile-prefix-map=\"$PWD\"=." \
    "-DCMAKE_CXX_FLAGS=-ffile-prefix-map=\"$PWD\"=." \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=15.0 \
    -DBUILD_SHARED_LIBS=OFF -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_CCACHE=OFF \
    -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_ACCELERATE=ON \
    -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_SERVER=OFF -DWHISPER_BUILD_IS_DEV=OFF \
    -DWHISPER_CURL=OFF -DWHISPER_COMMON_FFMPEG=OFF
"$cmake_bin" --build "$build_dir" --config Release --target whisper-cli --parallel 4
binary="$build_dir/bin/whisper-cli"
if otool -L "$binary" | tail -n +2 | grep -Ev '^[[:space:]]+(/usr/lib/|/System/Library/)'; then
    echo "Unexpected dynamic dependency in whisper-cli" >&2
    exit 1
fi

fetch https://raw.githubusercontent.com/openai/whisper/v20250625/LICENSE \
    "$out/OpenAI-Whisper-LICENSE.txt" b5d65a59060e68c4ff940e1eddfa6f94b2d68fdf58ed7f4dd57721c997e35e9d
cp "$source_dir/LICENSE" "$out/whisper.cpp-LICENSE.txt"
{
    echo "llamafile"
    sed -n '1,21s@^// *@@p' "$source_dir/ggml/src/ggml-cpu/llamafile/sgemm.cpp"
    echo
    echo "RoPE operations"
    sed 's/2023-2026 The ggml authors/2023 Jeffrey Quesnelle and Bowen Peng/' "$source_dir/LICENSE"
    echo
    echo "miniaudio"
    sed -n '/^This software is available as a choice of the following licenses/,$p' "$source_dir/examples/miniaudio.h"
    echo
    echo "stb_vorbis"
    sed -n '/^This software is available under 2 licenses/,$p' "$source_dir/examples/stb_vorbis.c"
} > "$out/Whisper-Dependencies.txt"
# Verify the executable can start without any downloaded model.
"$binary" --help > "$build_dir/whisper-help.txt" 2>&1
grep -q -- '--model' "$build_dir/whisper-help.txt"
install -m 755 "$binary" "$out/whisper-cli"
echo "Whisper $version runtime ready. No model weights were requested."
