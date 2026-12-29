# Editing a RecRec recording with a local agent

All edits are in `project.json`. The media beside it contains unedited recordings, including anything hidden, muted or trimmed away. Only share the rendered movie if those parts should stay private.

1. Close the project or coordinate with its owner. Make a copy of the manifest before editing. Preserve every media file.
2. Edit the JSON in place. For a new segment, copy a clip, give the copy a new UUID, and set both clips' trim points. The order of `clips` is playback order.
3. Run `recrec-cli validate .` from the project folder, then `recrec-cli render . preview.mp4 --height 720 --quality compact`. Use a new output name. The downloaded app includes the CLI at `/Applications/RecRec.app/Contents/MacOS/recrec-cli`. Source builds also provide `dist/recrec-cli`. The app loads external changes with **Project → Reload from disk**.

## Format v1

Keep every required property from the original. File paths are relative to this folder. Times are seconds on the **original screen track**, including after a trim or split. An interval includes its start and excludes its end. Coordinates are fractions of a 16:9 canvas measured from the top left. The picture fits inside the canvas with centered bars if needed.

| Property | How to edit it |
| --- | --- |
| `title`, `clips` | Project name and ordered take list. Keep `version` at 1. |
| `clip.id`, `name`, `video`, `duration` | Unique UUID, display name, relative video path and full original length. Keep duration intact when trimming. |
| `trimStart`, `trimEnd` | Absolute in and out points, with 0 ≤ start < end ≤ duration. |
| `camera` | Optional 16:9 rectangle with `file`, `visible`, center `x`, `y` in 0–1, and `size` in 0.05–1 as a fraction of both canvas width and height. Positions are clamped so the entire rectangle stays on-screen. Optional `moves` is a strictly time-ordered list of objects with `time`, `x`, `y`. Each change holds until the next move. |
| `audio[]` | Each has `id`, `name`, `file`, `volume` (linear 0–4, unity 1), `muted` (boolean), `offset` (positive delays, negative skips), and `silences` (array of objects with `start`, `end`). A movie can supply its own audio. |
| `zooms[]` | Each has `id`, `start`, `end`, center `x`, `y` in 0–1 and `scale` in 1–6. The last active zoom wins. The camera stays fixed relative to the canvas. |
| `captions[]` | Each has `id`, `start`, `end`, `text`. Prefer short, non-overlapping cues. Blank captions are omitted from subtitle files. |

Every id is a UUID. Use unique ids within each list. To put a replacement voiceover at 12 seconds, add a new audio track with offset 12. Add a silence from 12 to the end of the replacement on the old narration track. Keep the rest of the mix.

```sh
recrec-cli inspect .
recrec-cli captions . srt > subtitles.srt
recrec-cli captions . txt > transcript.txt
recrec-cli render . finished.mp4 --height 1080 --quality balanced
```

Use `--no-captions` for a clean video. Other output extensions are .mov and .webm. The validator checks references and edit ranges. Render a preview to check decodability and timing. If RecRec reports a concurrent edit, compare the `unsaved-*.json` draft with `project.json` before merging changes.
