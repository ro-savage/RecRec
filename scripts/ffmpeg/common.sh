# Source from the root of a RecRec checkout or an extracted FFmpeg source package.
sources="$base/sources"
out="$scratch/export"
work="$scratch/work"
prefix="$scratch/prefix"
archives=()
licenses="$out/licenses"
jobs="${RECREC_BUILD_JOBS:-8}"
mkdir -p "$sources" "$prefix" "$work" "$licenses"
export MACOSX_DEPLOYMENT_TARGET=15.0
export CC=clang CXX=clang++
export CFLAGS="-O2 -ffile-prefix-map=$scratch=."
export CXXFLAGS="$CFLAGS"
export PKG_CONFIG_LIBDIR="$prefix/lib/pkgconfig"
export GIT_CEILING_DIRECTORIES="$scratch"
unset PKG_CONFIG_PATH CPPFLAGS LDFLAGS LIBRARY_PATH CPATH
cmake="$(command -v cmake || true)"
if [[ -z "$cmake" ]]; then
    cmake="$PWD/.build/whisper-cache/cmake-4.5.2-macos-universal/CMake.app/Contents/bin/cmake"
fi
verified_source() {
    [[ -f "$1" ]] && [[ "$(shasum -a 256 "$1" | awk '{ print $1 }')" = "$2" ]]
}
fetch_source() {
    local url="$1" file="$sources/$2" digest="$3"
    archives+=("$file")
    if [[ -d vendor-archives ]]; then
        verified_source "vendor-archives/$2" "$digest" || { echo "Invalid source kit file $2" >&2; exit 1; }
        cp "vendor-archives/$2" "$file"
    elif ! verified_source "$file" "$digest"; then
        curl --fail --silent --show-error --location --proto '=https' --retry 3 \
            --connect-timeout 20 --output "$file.part" "$url"
        if ! verified_source "$file.part" "$digest"; then
            echo "Source verification failed for $2" >&2
            exit 1
        fi
        mv -f "$file.part" "$file"
    fi
}
