# RecRec

**[Download RecRec for Mac (.dmg)](https://github.com/ro-savage/RecRec/releases/latest/download/RecRec-arm64.dmg)** · [Website](https://recrec.ro-tools.com/) · [User guide](docs/guide.md) · [Report a bug](https://github.com/ro-savage/RecRec/issues)

RecRec is a free, open-source screen recorder and video editor for macOS. Record a demo, stitch together a few takes, fix a line of narration and share the result. Recording, editing, transcription and export run on your Mac without an account or subscription.

Your screen, webcam, microphone and system audio are saved separately. If your webcam covers the button you’re explaining, move it for those few seconds after recording. The original take stays intact.

![A frame from the Night Drive sample export showing a music sequencer, a rectangular presenter overlay and a caption](docs/night-drive.jpg)

*Night Drive is an editable 16-second demo. Choose **Try sample** to explore the editor without turning on your camera or microphone.*

## Install on a Mac

1. Download the [disk image](https://github.com/ro-savage/RecRec/releases/latest/download/RecRec-arm64.dmg) for **Apple silicon** (M-series Macs) running **macOS 15 or later**. [Release notes and SHA-256 checksum](https://github.com/ro-savage/RecRec/releases/latest) are available on GitHub.
2. Open the DMG, drag **RecRec** into **Applications**, then eject the disk image. The sample project and command-line editor are inside the app.
3. Open RecRec and choose **Try sample** or start a recording. **FFmpeg is included** for export, Google Drive uploads and Whisper transcription. No Homebrew or Terminal setup is needed for the download.

**This is an early preview.** The app is ad hoc signed and hasn’t been notarized by Apple. macOS may block it. Read [Apple’s guidance on downloaded apps](https://support.apple.com/en-us/102445) before deciding whether to open it. You can also build it from source.

## Build from source

Use Xcode with Swift 6.3 or newer, the macOS 26 SDK or newer and [Homebrew](https://brew.sh/).

```sh
git clone https://github.com/ro-savage/RecRec.git
cd RecRec
brew install cmake pkgconf ffmpeg
./scripts/build.sh
open dist/RecRec.app
```

The first build downloads dependencies and compiles the speech runtimes. On Apple silicon it also builds a standalone copy of FFmpeg from pinned sources. This takes several minutes and is cached for subsequent builds. The Homebrew FFmpeg package supplies tools for development and tests. Speech models are optional downloads. Keep the generated `Sample` folder beside `RecRec.app` for the demo. You’ll also find a command-line editor in `dist/recrec-cli`.

## Make your first recording

1. **Pick your inputs.** Choose a display or window, microphone, system sound and camera. You can show the pointer and highlight clicks. Camera and post-recording transcription start enabled.
2. **Choose what to capture.** Confirm your selection in the macOS picker. Drag your webcam into place during the ten-second countdown or while recording. **Start now** skips the countdown. **Stop** during the countdown cancels it.
3. **Stop and edit.** Trim, split or reorder takes, zoom into a detail, adjust the mix or re-record a sentence. Click **Record** to append another take.
4. **Export** an MP4, MOV or WebM at 720p through 4K. For a quick demo, try MP4 at 1080p with Balanced quality. Save captions as SRT or plain text, or include them in the video.

See the [editing guide](docs/guide.md#edit-and-export) for camera movement, zooms, voiceovers and keyboard shortcuts.

## On-device captions

RecRec transcribes saved audio after you stop recording. Choose a language and model in **Project → Transcription models…**. You can leave transcription off and add captions later.

| Engine | Requirements |
| --- | --- |
| Apple Speech (default) | A supported language and Mac running macOS 26 or later |
| Parakeet Unified | English, Apple silicon, macOS 26 or later, optional 614 MB download |
| Whisper Base | macOS 15 or later, optional English or multilingual download of about 148 MB each |

## Share a link with Google Drive

Google Drive is optional. Open **Project → Google Drive…** to connect your account and choose a folder. The public DMG and source builds require [one-time OAuth setup](docs/google-drive.md#configure-a-source-build). A team can [package a configured build](docs/google-drive.md#build-for-a-team-or-friends) so each person simply signs in.

**After setup, Upload immediately shares a new 1080p MP4 of your full edit with anyone who has the link.** Visible captions are included. RecRec checks viewer access before offering **Copy link**. The folder’s existing permissions still apply. Your individual tracks and project files stay local.

## Work with the project files

Projects autosave under `~/Movies/RecRec`. Each folder contains the original media and a readable `project.json` edit list. **Project → Show files in Finder** opens the folder. Share the exported video if you want to keep trimmed footage or muted tracks private.

You can [edit the project with a script or a file-capable AI assistant](docs/guide.md#edit-with-a-local-agent-or-script). The [project format](Resources/EDITING.md) and CLI work without an API key. Check the privacy settings of any external tool you give access to your files.

The installed CLI lives at `/Applications/RecRec.app/Contents/MacOS/recrec-cli`. From a source checkout, try the following commands after building.

```sh
./dist/recrec-cli inspect dist/Sample
./dist/recrec-cli validate dist/Sample
./dist/recrec-cli render dist/Sample /tmp/recrec-preview.mp4 --height 720 --quality compact
```

## Contribute

For support or privacy questions, email [ro@ro-tools.com](mailto:ro@ro-tools.com). Bug reports and pull requests are welcome. Include your macOS version, Mac model and steps to reproduce. Use the sample project when possible. Leave out personal recordings, transcripts and credentials.

Run `swift test` before submitting a change. See [development notes](CONTRIBUTING.md) for the helper tests, build dependencies and security checks.

## License

RecRec’s source code is available under the [MIT License](LICENSE). Third-party runtimes, dependencies and downloadable models retain their own licenses, including the [NVIDIA Open Model License](Resources/Parakeet/LICENSE.txt) for Parakeet.

RecRec runs [FFmpeg](https://ffmpeg.org/) as a separate executable. The bundled build uses the [GNU GPL version 2 or later](https://www.gnu.org/licenses/old-licenses/gpl-2.0.html). Download its [matching source, codecs and build scripts](https://github.com/ro-savage/RecRec/releases/latest/download/RecRec-FFmpeg-source.tar.gz) or choose the corresponding archive on the [release page for your version](https://github.com/ro-savage/RecRec/releases). See [FFmpeg notices](scripts/ffmpeg/NOTICE.txt).
