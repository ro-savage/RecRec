# RecRec

[Website](https://recrec.rowansavage.com/) · [User guide](docs/guide.md) · [Google Drive setup](docs/google-drive.md) · [Report a bug](https://github.com/ro-savage/RecRec/issues)

RecRec is a free, open-source screen recorder and video editor for macOS. Record a demo, stitch together a few takes, fix a line of narration and share the result. Recording, editing, transcription and export run on your Mac without an account or subscription.

Your screen, webcam, microphone and system audio are saved separately. If your webcam covers the button you’re explaining, move it for those few seconds after recording. The original take stays intact.

![A frame from the Night Drive sample export showing a music sequencer, a rectangular presenter overlay and a caption](docs/night-drive.jpg)

*Night Drive is a 16-second sample project included when you build RecRec. Open **Try sample** to edit it without turning on your camera or microphone.*

## Get started

**RecRec is currently distributed as source.** To build it you’ll need a Mac with Xcode, Swift 6.3 or newer, the macOS 26 SDK or newer and [Homebrew](https://brew.sh/). The resulting app runs on macOS 15 or later.

```sh
git clone https://github.com/ro-savage/RecRec.git
cd RecRec
brew install ffmpeg
./scripts/build.sh
open dist/RecRec.app
```

The first build downloads dependencies and builds the speech runtimes. Speech models are optional downloads. Keep the generated `Sample` folder beside `RecRec.app` for the demo. You’ll also find a command-line editor in `dist/recrec-cli`.

If someone gave you a built copy, install FFmpeg on your Mac for export and uploads, then open RecRec. Local builds use ad hoc signing by default and are not notarized.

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
| Whisper Base | macOS 15 or later and FFmpeg, optional English or multilingual download of about 148 MB each |

## Share a link with Google Drive

Google Drive is optional. Open **Project → Google Drive…** to connect your account and choose a folder. Builds from this repository require [one-time OAuth setup](docs/google-drive.md#configure-a-source-build). A team can ship a configured build so each person simply signs in.

**After setup, Upload immediately shares a new 1080p MP4 of your full edit with anyone who has the link.** Visible captions are included. RecRec checks viewer access before offering **Copy link**. The folder’s existing permissions still apply. Your individual tracks and project files stay local.

## Work with the project files

Projects autosave under `~/Movies/RecRec`. Each folder contains the original media and a readable `project.json` edit list. **Project → Show files in Finder** opens the folder. Share the exported video if you want to keep trimmed footage or muted tracks private.

You can [edit the project with a script or a file-capable AI assistant](docs/guide.md#edit-with-a-local-agent-or-script). The [project format](Resources/EDITING.md) and CLI work without an API key. Check the privacy settings of any external tool you give access to your files.

```sh
./dist/recrec-cli inspect dist/Sample
./dist/recrec-cli validate dist/Sample
./dist/recrec-cli render dist/Sample /tmp/recrec-preview.mp4 --height 720 --quality compact
```

## Contribute

Bug reports and pull requests are welcome. Include your macOS version, Mac model and steps to reproduce. Use the sample project when possible. Leave out personal recordings, transcripts and credentials.

Run `swift test` before submitting a change. See [development notes](CONTRIBUTING.md) for the helper tests, build dependencies and security checks.

## License

RecRec’s source code is available under the [MIT License](LICENSE). Third-party runtimes, dependencies and downloadable models retain their own licenses, including the [NVIDIA Open Model License](Resources/Parakeet/LICENSE.txt) for Parakeet.
