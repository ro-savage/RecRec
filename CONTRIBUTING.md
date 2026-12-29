# Contributing to RecRec

Use [GitHub Issues](https://github.com/ro-savage/RecRec/issues) to describe a bug or propose a change. Include steps to reproduce, expected and observed behavior, macOS version and Mac architecture. Reproduce media bugs with **Try sample** or generated footage. Avoid posting personal recordings, transcripts, logs containing local paths, tokens or client configuration.

## Build

Follow [Build from source](README.md#build-from-source). Use Xcode with Swift 6.3 or later and the macOS 26 SDK or later. The main Swift package uses Swift 5 language mode with a macOS 15 deployment target. Development tests and the standalone CLI use FFmpeg and ffprobe from Homebrew or PATH. Intel source builds also require an external FFmpeg installation.

Apple silicon app builds compile a separate FFmpeg executable with static x264, x265, libvpx and Opus libraries. See [the helper build](scripts/ffmpeg/README.txt). To bound compilation load, set `RECREC_BUILD_JOBS`. The installer verifies upstream source checksums, disables network support in FFmpeg and rejects non-system libraries. The app and its embedded CLI resolve FFmpeg inside the app. Only the test tools need ffprobe.

The first package build compiles [whisper.cpp](https://github.com/ggml-org/whisper.cpp/releases/tag/v1.9.6) with CMake. It uses a verified download under `.build` if CMake is missing. On Apple silicon a separate macOS 26+ helper uses [AnySpeechRecognizer](https://github.com/mattt/AnySpeechRecognizer/tree/0.5.1). Its dependencies are pinned in `Tools/Parakeet/Package.resolved`. Model downloads are optional in the app.

The packaging script writes to `dist/`. Use `RECREC_SIGN_IDENTITY` to select an existing signing identity. The default ad hoc signature changes across builds and can cause macOS to request device permissions again. The script checks the bundle signature and verifies that source selection stays scoped to the system picker.

## Make a disk image

Run `./scripts/build.sh --dmg` from a clean checkout on Apple silicon. It refuses a configured Google client. The script tests all three exports and Whisper audio conversion with the bundled tools, then writes a read-only disk image under `dist/`. Check the mounted contents and signature. Publish the DMG, `RecRec-FFmpeg-source.tar.gz` and both matching SHA-256 files together on the same release. Keep the rest of `dist/` private.

## Test

```sh
swift test
./scripts/build.sh
./dist/recrec-cli validate dist/Sample
```

On an Apple silicon Mac with macOS 26 or newer, also run the helper tests.

```sh
swift test -c release --package-path Tools/Parakeet --scratch-path .build/ParakeetHelper --disable-automatic-resolution
```

Tests use generated media, mock Google responses and a local browser callback. Some checks skip when FFmpeg, a model or a helper is unavailable. Don't enable real capture, sign in or publish a video for automated tests. To generate a separate demo, run `./scripts/make-demo.sh /tmp/MyNewSample` with a fresh destination.

## Project layout

- `Sources/RecCore` defines the [project format](Resources/EDITING.md), validation, subtitle timing and rendering shared with the CLI. Preserve backward compatibility.
- `Sources/RecRec` contains the SwiftUI app, capture engine, timeline, transcription and optional Google Drive integration.
- `Sources/recrec-cli` provides local automation. The [guide](docs/guide.md#edit-with-a-local-agent-or-script) has examples.
- `Tools/Parakeet` isolates the newer Core ML runtime from the main app.

## Before a pull request

Stage only the files you intend to share. Review `git diff --cached` and run `./scripts/check-public.sh`. It checks the full staged snapshot for excluded paths and credential patterns, and runs [Gitleaks](https://github.com/gitleaks/gitleaks) when installed. Install it with `brew install gitleaks` for the full check. The script checks the index, so also review earlier commits on your branch.

Keep all real Google client files outside the repository. The [team build instructions](docs/google-drive.md#build-for-a-team-or-friends) describe how to configure a local distribution. Never publish a configured application, Keychain contents, signing material or token in the repository, a pull request or a build log.
