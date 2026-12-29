fetch_source https://ffmpeg.org/releases/ffmpeg-9.1.tar.xz \
    ffmpeg-9.1.tar.xz 1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433
mkdir -p "$work/ffmpeg"
tar -xf "$sources/ffmpeg-9.1.tar.xz" --strip-components 1 -C "$work/ffmpeg"
(
    cd "$work/ffmpeg"
    # Only link the selected static codecs and system libraries. zlib is needed
    # to decode the PNG caption overlays. No network or capture devices.
    ./configure --enable-static --disable-shared --disable-autodetect \
        --disable-network --disable-doc --disable-debug --disable-ffplay \
        --disable-devices --enable-indev=lavfi --enable-zlib --enable-gpl \
        --pkg-config-flags=--static --enable-libx264 --enable-libx265 \
        --enable-libopus --enable-libvpx --disable-encoders \
        --enable-encoder=libx264,libx265,libvpx_vp9,libopus,aac,pcm_s16le,pcm_f32le,rawvideo,wrapped_avframe,png
    make -j "$jobs" ffmpeg ffprobe
    cp COPYING.GPLv2 "$licenses/FFmpeg-COPYING.GPLv2.txt"
    cp LICENSE.md "$licenses/FFmpeg-LICENSE.md"
    install -m 755 ffmpeg "$out/ffmpeg"
    install -m 755 ffprobe "$out/ffprobe"
)
