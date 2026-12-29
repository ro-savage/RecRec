# Sourced by the FFmpeg build. RecRec's HEVC exports use 8-bit yuv420p.
fetch_source https://github.com/Multicorewareinc/x265/releases/download/4.3/x265_4.3.tar.gz \
    x265_4.3.tar.gz 83c53e4c8bbb8f1e33ed59e10a7d621d1d7801ca853910c3eb41f038b8ffb121
tar -xzf "$sources/x265_4.3.tar.gz" -C "$work"
"$cmake" -S "$work/x265_4.3/source" -B "$work/build-x265" \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$prefix" \
    -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOSX_DEPLOYMENT_TARGET" \
    -DENABLE_SHARED=OFF -DENABLE_CLI=OFF -DHIGH_BIT_DEPTH=OFF \
    -DENABLE_SVE=OFF -DENABLE_SVE2=OFF -DENABLE_SVE2_BITPERM=OFF
"$cmake" --build "$work/build-x265" --parallel "$jobs"
"$cmake" --install "$work/build-x265"
cp "$work/x265_4.3/COPYING" "$licenses/x265-COPYING.txt"
