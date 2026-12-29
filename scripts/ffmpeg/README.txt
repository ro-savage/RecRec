Rebuilding RecRec's FFmpeg helper
=================================

The vendor-archives directory in this source package contains the complete,
unmodified upstream sources for FFmpeg 9.1, x264 r3222, x265 4.3, libvpx
1.17.0 and Opus 1.6.1. scripts/ffmpeg contains all build commands and
archive SHA-256 checks. See scripts/ffmpeg/NOTICE.txt for license details.
The MIT license at the root covers RecRec's own build scripts only.

On an Apple silicon Mac with Xcode command line tools, CMake and pkg-config
(Homebrew packages cmake and pkgconf), run from this directory:

    ./scripts/ffmpeg/build.sh

No network is needed when building from the complete source package.
The same script in the RecRec checkout downloads pinned sources on first use.
Set RECREC_BUILD_JOBS to control parallelism. The default is eight jobs.

The output .build/ffmpeg/arm64/ffmpeg targets macOS 15 or later and uses
the system zlib. The ffprobe executable is for tests only. RecRec installs
the ffmpeg executable into RecRec.app/Contents/MacOS and signs the app
and its helpers. RecRec communicates with the helper through command-line
arguments, files and pipes.
