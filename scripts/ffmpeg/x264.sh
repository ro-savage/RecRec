# VideoLAN stable r3222, mirrored at github.com/mirror/x264.
fetch_source https://codeload.github.com/mirror/x264/tar.gz/b35605ace3ddf7c1a5d67a2eb553f034aef41d55 \
    x264-r3222.tar.gz cd71a7515b0e9a012e1ac9b1f8415bebcaf6fc97d4db32286642ac4c0fbe24f9
mkdir -p "$work/x264"
tar -xzf "$sources/x264-r3222.tar.gz" --strip-components 1 -C "$work/x264"
(
    cd "$work/x264"
    ./configure --prefix="$prefix" --enable-static --disable-cli --disable-opencl --bit-depth=8
    make -j "$jobs"
    make install
    cp COPYING "$licenses/x264-COPYING.txt"
    cp AUTHORS "$licenses/x264-AUTHORS.txt"
)
