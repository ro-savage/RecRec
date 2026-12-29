import Foundation

/// One encoding pass. Each take contributes a 30 fps picture and a stereo
/// 48 kHz soundtrack of exactly the same length, even for silent recordings.
struct RenderGraph {
    let directory: URL
    let options: RenderOptions
    private var arguments: [String] = []
    private var inputCount = 0
    private var filters: [String] = []

    init(directory: URL, options: RenderOptions) {
        self.directory = directory
        self.options = options
    }

    mutating func build(
        _ project: Project, temp: URL, checkCancellation: () throws -> Void
    ) throws -> [String] {
        guard project.duration < Double(Int32.max / 30) else { throw RecError("This timeline is too long to export.") }
        var elapsed = 0.0, frames = 0
        var takes = ""
        for (i, clip) in project.clips.enumerated() {
            try checkCancellation()
            elapsed += clip.length
            // Round the cumulative duration, so arbitrary cuts don't introduce drift.
            let count = max(1, Int((elapsed * 30).rounded()) - frames)
            frames += count
            screen(clip, index: i, count: count)
            sound(clip, index: i, count: count)
            takes += "[v\(i)][a\(i)]"
        }
        filters.append(takes + "concat=n=\(project.clips.count):v=1:a=1[screen][mix]")
        var picture = "[screen]"
        let timeline = options.burnCaptions ? project.timelineCaptions : []
        if !timeline.isEmpty {
            let captions = try options.captionSequence(timeline, in: temp, checkCancellation: checkCancellation)
            arguments += ["-f", "concat", "-safe", "0", "-i", captions.path]
            filters.append("[screen][\(inputCount):v]overlay=x=0:y=H-h-\(Int(Double(options.height) * 0.06))[subbed]")
            picture = "[subbed]"
        }
        let file = temp.appendingPathComponent("filters.txt")
        try filters.joined(separator: ";\n").write(to: file, atomically: true, encoding: .utf8)
        // A final transparent PNG can have a timestamp just beyond the last
        // screen frame. Limit the muxer to the exact length of the take list.
        return arguments + ["-/filter_complex", file.path, "-map", picture, "-map", "[mix]",
                            "-t", decimal(Double(frames) / 30)]
    }

    /// Preserve the preceding keyframe when seeking into sparse screen recordings.
    /// The fps filter then supplies the correct frame at the cut.
    private mutating func source(_ path: String, start: Double, video: Bool) -> String {
        arguments += ["-protocol_whitelist", "file", "-threads", "2"]
        if start > 0 {
            if video { arguments.append("-noaccurate_seek") }
            arguments += ["-ss", decimal(start)]
        }
        arguments += ["-i", directory.appendingPathComponent(path).path]
        defer { inputCount += 1 }
        return "[\(inputCount):\(video ? "v" : "a"):0]"
    }

    private mutating func screen(_ clip: Clip, index i: Int, count: Int) {
        let w = options.width, h = options.height
        let timing = "fps=30:start_time=0:eof_action=pass,tpad=stop_mode=clone:stop=\(count),trim=end_frame=\(count),setpts=PTS-STARTPTS"
        var screen = source(clip.video, start: clip.trimStart, video: true) + timing
        let zooms = clip.zooms.filter { $0.end > clip.trimStart && $0.start < clip.trimEnd }
        if zooms.isEmpty {
            screen += ",scale=\(w):\(h):force_original_aspect_ratio=decrease:force_divisible_by=2:reset_sar=1"
            screen += ",pad=\(w):\(h):(ow-iw)/2:(oh-ih)/2"
        } else {
            // Apply the crop at source resolution to retain fine screen detail.
            let cues = OverlayCue.changes(for: zooms.map {
                TimeSpan(start: max(0, $0.start - clip.trimStart), end: min(clip.trimEnd, $0.end) - clip.trimStart)
            })
            func value(_ field: KeyPath<Zoom, Double>, _ fallback: String) -> String {
                OverlayCue.expression(cues[...], frame: "on") { index in
                    guard let index else { return fallback }
                    return decimal(zooms[index][keyPath: field])
                }
            }
            let scale = value(\.scale, "1")
            let x = value(\.x, "0.5")
            let y = value(\.y, "0.5")
            screen += ",scale='ceil(iw*sar/2)*2':'ceil(ih/2)*2',setsar=1,pad=aspect=16/9:x=(ow-iw)/2:y=(oh-ih)/2"
            screen += ",zoompan=z='\(scale)':x='iw*(\(x)-0.5/zoom)':y='ih*(\(y)-0.5/zoom)':d=1:s=\(w)x\(h):fps=30"
        }
        screen += ",setsar=1,format=yuv420p"
        guard let camera = clip.camera, camera.visible else {
            filters.append(screen + "[v\(i)]")
            return
        }
        filters.append(screen + "[base\(i)]")
        let width = 2 * Int((camera.size * Double(w) / 2).rounded())
        let height = 2 * Int((camera.size * Double(h) / 2).rounded())
        // Retain the last placement before a cut and step at each subsequent drag.
        let initial = camera.position(at: clip.trimStart)
        let moves = (camera.moves ?? []).filter { $0.time > clip.trimStart && $0.time < clip.trimEnd }.map(camera.fitted)
        let positions = [OverlayCue(frame: 0, index: nil)] + moves.enumerated().map { index, move in
            OverlayCue(frame: OverlayCue.firstFrame(at: move.time - clip.trimStart), index: index)
        }
        func origin(_ field: KeyPath<CameraMove, Double>, extent: Int, side: Int) -> String {
            OverlayCue.expression(positions[...], frame: "round(t*30)") { index in
                let move = index.map { moves[$0] } ?? initial
                let offset = Int((move[keyPath: field] * Double(extent)).rounded()) - side / 2
                return String(min(extent - side, max(0, offset)))
            }
        }
        let left = origin(\.x, extent: w, side: width), top = origin(\.y, extent: h, side: height)
        let input = source(camera.file, start: clip.trimStart, video: true)
        // Match AVPlayerLayer.resizeAspectFill, preserving the camera's proportions.
        let scale = "scale=\(width):\(height):force_original_aspect_ratio=increase:force_divisible_by=2:reset_sar=1"
        filters.append(input + timing + ",\(scale),crop=\(width):\(height),format=yuv420p[cam\(i)]")
        filters.append("[base\(i)][cam\(i)]overlay=x='\(left)':y='\(top)'[v\(i)]")
    }

    private mutating func sound(_ clip: Clip, index i: Int, count: Int) {
        // The first input supplies a clock and silence beyond the end of short tracks.
        let samples = count * 1600
        filters.append("anullsrc=r=48000:cl=stereo,atrim=end_sample=\(samples),aformat=sample_fmts=fltp[clock\(i)]")
        var pins = ["[clock\(i)]"]
        for track in clip.audio where !track.muted && track.volume > 0 && track.offset < clip.trimEnd {
            let start = clip.trimStart - track.offset
            let delay = Int((max(0, -start) * 48000).rounded())
            var audio = source(track.file, start: max(0, start), video: false)
            audio += "aresample=48000:async=1:first_pts=0,aformat=sample_fmts=fltp:channel_layouts=stereo"
            if delay > 0 { audio += ",adelay=\(delay)S:all=1" }
            if track.volume != 1 { audio += ",volume=\(decimal(track.volume))" }
            if !track.silences.isEmpty {
                // Short blocks bound silence timing error to 5 ms.
                audio += ",asetnsamples=n=240:p=0"
                for silence in track.silences {
                    let from = decimal(silence.start - clip.trimStart), to = decimal(silence.end - clip.trimStart)
                    audio += ",volume=0:enable='gte(t,\(from))*lt(t,\(to))'"
                }
            }
            let pin = "[track\(i)_\(pins.count)]"
            filters.append(audio + pin)
            pins.append(pin)
        }
        let mix = pins.count > 1
            ? "amix=inputs=\(pins.count):duration=first:normalize=0,alimiter=limit=0.97:level=0:latency=1"
            : "anull"
        filters.append(pins.joined() + mix + "[a\(i)]")
    }

    private func decimal(_ value: Double) -> String {
        String(format: "%.8f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}

/// An effect switches at the first frame at or after each
/// boundary. The last active item wins and earlier items resume when it ends.
struct OverlayCue {
    let frame: Int
    let index: Int?

    static func firstFrame(at seconds: Double) -> Int {
        Int(ceil(seconds * 30 - 1e-7))
    }

    // A balanced lookup keeps FFmpeg's parser stack shallow for long tutorials.
    static func expression(_ keys: ArraySlice<OverlayCue>, frame: String, value: (Int?) -> String) -> String {
        guard keys.count > 1 else { return value(keys.first?.index) }
        let middle = keys.startIndex + keys.count / 2
        let left = expression(keys[..<middle], frame: frame, value: value)
        let right = expression(keys[middle...], frame: frame, value: value)
        return "if(lt(\(frame),\(keys[middle].frame)),\(left),\(right))"
    }

    static func changes(for ranges: [TimeSpan]) -> [OverlayCue] {
        var events: [Int: [Int]] = [0: []]
        for (index, span) in ranges.enumerated() {
            let start = firstFrame(at: span.start)
            let end = firstFrame(at: span.end)
            guard start < end else { continue }
            events[start, default: []].append(index)
            events[end, default: []].append(index)
        }
        var active = Set<Int>(), result: [OverlayCue] = []
        for frame in events.keys.sorted() {
            active.formSymmetricDifference(events[frame] ?? [])
            let current = active.max()
            if result.isEmpty || current != result.last?.index {
                result.append(OverlayCue(frame: frame, index: current))
            }
        }
        return result
    }
}
