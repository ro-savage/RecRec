# Using RecRec

[Back to RecRec](../README.md) · [Google Drive](google-drive.md)

## Start a project

- **Try sample** opens an editable copy under `~/Movies/RecRec/Night Drive Sample`. Subsequent visits reopen your edits. Play with Space, jump to a zoom, move the camera, change a track's gain, and export. No recording permissions are needed.
- Use **File → New project** (⌘N) to leave the sample and start fresh. **Record** inside an existing project appends a take. **Open project** accepts a project folder or its project.json. **Import movie** copies playable source movies into the project. H.264 and HEVC in MP4 or MOV are good starting points.
- **Project → Show files in Finder** reveals the edit list. New recordings default to `~/Movies/RecRec`. A new folder is created when you first record or import. Edits autosave and the toolbar arrows undo or redo project changes during this session.

## Record

1. **Camera is enabled by default.** It stays idle until you choose a recording source. Turn it off in setup to skip webcam preview and recording. Choose the mic and camera from their device menus. Toggle system sound, camera, cursor and click highlighting independently. Click rings require a visible cursor. System sound follows the capture filter macOS provides, which can include other sound from the selected app. Use headphones to avoid recording speaker output twice.
2. **Transcribe after recording** is on by default. Pick microphone or system audio when both are enabled. Choose a language and engine. Apple Speech is the default. See [Transcription](#transcription).
3. Click **Choose a screen** or **Window** and confirm the source in the macOS picker. With Camera enabled, grant camera access if asked. The full **10-second countdown** begins once the preview is ready. Drag the rectangular preview into position. **Stop** cancels, closes the camera and returns to setup without saving a take. **Start now** skips the remaining time.
4. Recording starts after the countdown. If prompted, grant access to the microphone. The final preview location becomes the camera’s starting position. Only moves made during recording create timed position changes in the editor.
5. Click **Stop** in the floating control or menu bar. RecRec saves the take, then transcribes the completed file if enabled. Cancelling transcription keeps the recording. Pick a source again for each new take.

The [macOS picker](https://developer.apple.com/videos/play/wwdc2023/10053/?time=395) gives RecRec access to the selected content for this session. Microphone and camera have separate permissions in **System Settings → Privacy & Security**. Protected video can appear blank.

Screen capture is H.264 at up to 30 fps within a 4K envelope, with sparse frames for still content. The optional camera is an independent H.264 track. Mic and system audio are separate 48 kHz AAC tracks. The mouse and click effects are part of the screen image.

## Transcription

Recognition runs on saved files, on this Mac. You can turn it off before choosing a screen. To transcribe an earlier take or voiceover, select **Captions → Transcribe a track** (or **Replace from audio**) and choose a source. Review caption timing before export.

Open **Project → Transcription models…** or use **Models…** in recording setup or Captions. The list reflects the selected language. Choose **Download** to install a missing model and **Use** to select a ready one. RecRec remembers your selection. It never switches engines on an error or fetches speech weights when opening a project, recording or transcribing. The caption inspector shows the last engine used in this session.

| Engine | Availability | How it works |
| --- | --- | --- |
| **Apple Speech** (default) | Supported macOS 26+ systems | Uses [SpeechAnalyzer and SpeechTranscriber](https://developer.apple.com/videos/play/wwdc2025/277/) with the selected system language. Missing languages can be installed through Apple. |
| **Parakeet Unified** | English, Apple silicon, macOS 26+ | Optional 614 MB [NVIDIA Unified EN 0.6B Core ML conversion](https://huggingface.co/mattt/parakeet-unified-en-0.6b-coreml). RecRec downloads the file-transcription components only. [NVIDIA Open Model License](../Resources/Parakeet/LICENSE.txt) and [attribution](../Resources/Parakeet/NOTICE.txt). |
| **Whisper** | macOS 15+ | The Apple silicon app includes FFmpeg. Download a [Whisper Base](https://github.com/ggml-org/whisper.cpp) model, about 148 MB per file. English uses Base.en by default, other languages use multilingual Base. Existing compatible weights are reused. |

Model files stay separate from the app. Whisper downloads are verified before installation in `~/Library/Application Support/RecRec/Models/`. Existing user-installed `ggml-*.bin` files and the earlier `RecRec Models` folder beside the app are recognized. An explicit `RECREC_WHISPER_MODEL` path overrides discovery. Parakeet's pinned model cache is in the `Parakeet` subdirectory of the same Application Support folder. The helper checks its installation locally. The model download actions contact Apple or Hugging Face and never send your audio.

## Edit and export

| Goal | Controls |
| --- | --- |
| Trim and assemble | Drag on the timeline. Use **Set in here**, **Set out here** or enter seconds. **Split** (⌘B) makes two clips referencing the same source. Select a take and use the left/right arrows to reorder. Trash removes references from the edit. |
| Move the camera | In **Video**, drag the camera in the preview or adjust its size. **Add position here** starts a new position at the playhead. Drag to set it. A position holds until the next change. |
| Zoom | In **Video → Zooms**, choose **Add here**, edit the range and scale, and drag the focus box. Zoom affects the screen layer only. |
| Mix sound | In **Audio**, mute, adjust gain, shift a track's offset, or silence an interval. Use **Import** inside Audio to add a music or narration file at the playhead. |
| Narrate later | **Voiceover** records a new layer from the playhead as the take plays. Choose a microphone in **Audio**. Stop manually or at the take's end. |
| Re-record a line | Put the playhead at the mistake. Click **Re-record** on the old track. RecRec mutes that track during monitoring and silences just the replacement interval in the edit. Undo to revert, or remove the new layer and clear the silence on the original. |
| Edit words | In **Captions**, transcribe any one source track, add or revise timed text, and save the entire trimmed project as SRT or plain text. Re-transcribing replaces that take's captions. It uses source audio plus the track offset. Check words and timing after changing the mix. |
| Export | Click **Export** (⌘E). Choose MP4 (H.264/AAC), MOV (HEVC/AAC) or WebM (VP9/Opus). Select 720p, 1080p, 1440p or 2160p, compact/balanced/high quality, and optional burned captions. Output is 16:9 at 30 fps. Other aspect ratios are fitted with centered bars. |

For compact sharing, start with MP4, 1080p and Balanced. Compact reduces file size at the expense of fine detail. HEVC and VP9 can take longer. The raw project retains original media including anything trimmed, hidden or muted. Share the rendered copy if those sections should stay private.

## Edit with a local agent or script

Give a file-capable agent access to the project folder and `/Applications/RecRec.app/Contents/MacOS/recrec-cli` or the source build’s `dist/recrec-cli`. RecRec doesn't need provider credentials. The agent's own app determines how it accesses local files and what the user's plan includes. A chat interface without file or terminal access cannot directly change the folder. There is no separate MCP server to run.

An example request for a local agent follows.

> Read EDITING.md and project.json. Back up the edit list. Trim the first two seconds, reduce the system track to 35%, add a 1.7× zoom on the top right from original seconds 5 to 8, validate and render a compact preview. Leave original media intact.

[EDITING.md](../Resources/EDITING.md) documents the versioned schema. New app projects include it. The full project is portable. Agent edits can be loaded with **Project → Reload from disk** (⇧⌘R). Avoid simultaneous writers. If the editor sees an external change during autosave, it leaves project.json alone and saves the local draft as `unsaved-*.json`. Compare both files before merging.

```sh
./dist/recrec-cli inspect dist/Sample
./dist/recrec-cli validate dist/Sample
./dist/recrec-cli captions dist/Sample srt
./dist/recrec-cli render dist/Sample /tmp/recrec-preview.mp4 --height 720 --quality compact
./dist/recrec-cli --help
```
