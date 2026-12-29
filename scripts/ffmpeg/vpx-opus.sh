# Sourced from the FFmpeg builder. Archive hashes match Homebrew's libvpx and opus formulas.
fetch_source https://github.com/webmproject/libvpx/archive/refs/tags/v1.17.0.tar.gz \
    libvpx-1.17.0.tar.gz 1020f184046187baa2985dbde38e0691f49c44088bca7a1842b0236c6081dc0a
fetch_source https://ftp.osuosl.org/pub/xiph/releases/opus/opus-1.6.1.tar.gz \
    opus-1.6.1.tar.gz 6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1

tar -xzf "$sources/libvpx-1.17.0.tar.gz" -C "$work"
(
    cd "$work/libvpx-1.17.0"
    # Darwin 24 is macOS 15. libvpx embeds configure arguments in its binary,
    # so give make the actual staging path instead of passing it to configure.
    ./configure --target=arm64-darwin24-gcc --disable-shared --enable-static \
        --enable-pic --enable-runtime-cpu-detect --enable-vp9-highbitdepth \
        --disable-examples --disable-tools --disable-unit-tests --disable-docs \
        --disable-libyuv --disable-webm-io --disable-dependency-tracking
    make -j "$jobs" install PREFIX="$prefix" DIST_DIR="$prefix"
    cp LICENSE "$licenses/libvpx-LICENSE.txt"
    cp PATENTS "$licenses/libvpx-PATENTS.txt"
)

tar -xzf "$sources/opus-1.6.1.tar.gz" -C "$work"
(
    cd "$work/opus-1.6.1"
    ./configure --prefix="$prefix" --disable-shared --enable-static \
        --disable-doc --disable-extra-programs
    make -j "$jobs"
    make install
    cp COPYING "$licenses/opus-COPYING.txt"
)
