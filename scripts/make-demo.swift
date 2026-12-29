import AppKit
import CoreText

// A fictional step sequencer, its soundtrack and an illustrated presenter.
// Coordinates are in canvas pixels, measured from the top left.
private let ink = 0x161529, white = 0xfaf9ff, lavender = 0xb0a8ff, coral = 0xff6977
private let palette = [coral, lavender, 0x75ddce, 0xffb469]
private let parts = ["Lead", "Keys", "Bass", "Kick"]
private let patterns: [Set<Int>] = [[0, 3, 6, 10, 12, 14], [0, 4, 8, 12], [0, 2, 7, 8, 10, 15], [0, 4, 8, 12]]
private let lines = [
    ["Here’s my latest loop. Watch the pattern as it plays.", "I’ll add one more note right here."],
    ["Now listen to the keys.", "I’ll turn them up so you can hear the chords."]
]

private func ease(_ seconds: Double) -> Double {
    let t = max(0, min(1, seconds))
    return t * t * (3 - 2 * t)
}

private func keys(_ take: Int, _ time: Double) -> Double {
    take == 0 ? 0.21 : 0.21 + 0.58 * ease((time - 4.7) / 1.5)
}

private func lit(_ row: Int, _ step: Int, _ take: Int, _ time: Double) -> Bool {
    patterns[row].contains(step) || (row == 0 && step == 9 && (take == 1 || time >= 5.1))
}

private func color(_ hex: Int, _ alpha: Double = 1) -> CGColor {
    CGColor(red: Double(hex >> 16) / 255, green: Double((hex >> 8) & 255) / 255,
            blue: Double(hex & 255) / 255, alpha: alpha)
}

private struct Canvas {
    let g: CGContext

    func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ c: Int,
             _ radius: Double = 0, _ opacity: Double = 1) {
        g.setFillColor(color(c, opacity))
        g.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h),
                         cornerWidth: radius, cornerHeight: radius, transform: nil))
        g.fillPath()
    }

    func disk(_ x: Double, _ y: Double, _ r: Double, _ c: Int, _ a: Double = 1) {
        g.setFillColor(color(c, a))
        g.fillEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }

    func polygon(_ pairs: [(Double, Double)], _ c: Int) {
        g.setFillColor(color(c))
        g.addLines(between: pairs.map { CGPoint(x: $0.0, y: $0.1) })
        g.closePath()
        g.fillPath()
    }

    func text(_ value: String, _ x: Double, _ y: Double, _ size: Double, _ c: Int, _ bold: Bool = false) {
        let font = NSFont.systemFont(ofSize: size, weight: bold ? .bold : .medium)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: [
            .font: font, .foregroundColor: NSColor(cgColor: color(c))!
        ]))
        g.saveGState()
        g.translateBy(x: x, y: y)
        g.scaleBy(x: 1, y: -1)
        g.textPosition = .zero
        CTLineDraw(line, g)
        g.restoreGState()
    }

    func artwork() {
        g.saveGState()
        g.translateBy(x: 102, y: 150)
        g.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 120, height: 120),
                         cornerWidth: 19, cornerHeight: 19, transform: nil))
        g.clip()
        box(0, 0, 120, 120, 0x655be1)
        for i in 1...20 {
            disk(Double(i * 53 % 120), Double(i * 31 % 70), i % 3 == 0 ? 1.4 : 0.7, white)
        }
        disk(69, 61, 32, 0xffb773)
        for i in 0..<6 { box(25, 57 + Double(i) * 6, 85, Double(i + 1) * 0.55, 0x655be1) }
        polygon([(0, 70), (26, 51), (76, 88), (108, 62), (120, 68), (120, 120), (0, 120)], 0x35316e)
        polygon([(0, 90), (34, 72), (54, 83), (120, 58), (120, 120), (0, 120)], ink)
        polygon([(65, 82), (85, 120), (26, 120)], coral)
        polygon([(65, 82), (69, 120), (46, 120)], 0xffb773)
        g.restoreGState()
    }

    func screen(_ take: Int, _ t: Double) {
        let active = Int(t * 4) % 16
        box(0, 0, 1280, 720, 0x131227)
        box(42, 38, 1196, 628, 0x24223e, 30)
        box(42, 116, 1196, 1, white, 0, 0.11)
        for (i, length) in [16.0, 30, 42, 22, 12].enumerated() {
            box(96 + Double(i) * 8, 78 - length / 2, 5, length, coral, 2.5)
        }
        text("Looplight", 151, 89, 31, white, true)
        box(488, 55, 308, 46, ink, 23)
        box(take == 0 ? 492 : 642, 59, 150, 38, 0x484372, 19)
        text("Pattern", 535, 85, 20, take == 0 ? white : lavender, true)
        text("Mixer", 691, 85, 20, take == 1 ? white : lavender, true)
        text("120 BPM", 993, 86, 24, lavender, true)
        disk(1150, 78, 24, coral)
        for x in [1141.0, 1153] { box(x, 69, 6, 18, ink, 2) }
        artwork()
        text("Night Drive", 250, 211, 52, white, true)
        text("F minor    /    4 bars", 254, 249, 24, lavender)
        for i in 0..<105 {
            let position = Double(i) / 105
            let length = 7 + abs(sin(Double(i) * 8.7)) * (21 + 55 * pow(cos(Double(i) * 0.15), 2))
            box(613 + 550 * position, 211 - length / 2, 3, length,
                position < t.truncatingRemainder(dividingBy: 4) / 4 ? coral : 0x7a74af, 1.5)
        }
        let center = 613 + 550 * t.truncatingRemainder(dividingBy: 4) / 4
        box(center, 164, 3, 95, white, 1.5)
        disk(center + 1.5, 164, 5, white)
        box(78, 302, 1124, 260, ink, 20)
        for row in 0..<4 {
            let y = 347 + 56 * Double(row), c = palette[row]
            disk(114, y, 7, c)
            text(parts[row], 138, y + 9, 26, white, true)
            if take == 0 {
                for step in 0..<16 {
                    let x = 239 + 54 * Double(step)
                    let on = lit(row, step, take, t)
                    box(x, y - 21, 47, 42, on ? c : 0x302f4e, 8)
                    if active == step { box(x, y - 21, 47, 42, white, 8, on ? 0.32 : 0.16) }
                }
            } else {
                let amount = [0.70, keys(take, t), 0.50, 0.62][row]
                box(251, y - 5, 694, 10, 0x393756, 5)
                box(251, y - 5, 694 * amount, 10, c, 5)
                disk(251 + 694 * amount, y, 14, white)
                disk(251 + 694 * amount, y, 6, c)
                text("\(Int((amount * 100).rounded()))%", 971, y + 8, 22, c, true)
            }
        }
        if take == 0 { box(239 + Double(active) * 54, 311, 47, 5, white, 2.5) }
        let click = take == 0 ? 5.1 : 4.7
        let go = ease((t - 2.1) / 1.55)
        let x = 690 + go * ((take == 0 ? 749 : 251 + 694 * keys(take, t)) - 690)
        let y = 247 + go * (take == 0 ? 99 : 156)
        if t >= click && t < click + 0.5 {
            let age = (t - click) * 2
            g.setLineWidth(4)
            g.setStrokeColor(color(white, 1 - age))
            let r = 15 + age * 30
            g.strokeEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
        }
        g.translateBy(x: x, y: y)
        polygon([(-2, -4), (27, 24), (15, 25), (23, 40), (12, 45), (5, 29), (-3, 37)], ink)
        polygon([(0, 0), (22, 22), (12, 23), (20, 39), (13, 42), (6, 26), (0, 32)], white)
    }

    func presenter(_ t: Double) {
        box(0, 0, 704, 396, 0xffb78f)
        g.translateBy(x: 160, y: 6)
        disk(191, 193, 183, 0xff8c80)
        let dark = 0x241b41, skin = 0xf5ae83
        g.translateBy(x: 192 + 3 * sin(t * 2), y: 186 + 4 * sin(t * 4))
        g.rotate(by: 0.05 * sin(t * 3))
        box(-125, -118, 250, 281, dark, 108)
        disk(0, 231, 136, 0x6153de)
        box(-36, 65, 72, 71, 0xdf825f, 31)
        box(-93, -83, 186, 194, skin, 89)
        disk(-66, -88, 67, dark)
        disk(58, -91, 66, dark)
        disk(14, -111, 60, dark)
        for side in [-1.0, 1] {
            disk(side * 88, 21, 23, skin)
            box(side * 43 - 15, -10, 30, 7, dark, 3)
            let blink = t.truncatingRemainder(dividingBy: 3.25)
            let eye = blink > 2.1 && blink < 2.25 ? 4.0 : 22.0
            box(side * 43 - 6, 18 - eye / 2, 12, eye, dark, 6)
            disk(side * 60, 44, 12, 0xf5756b, 0.7)
            box(side * 118 - 16, -26, 32, 84, lavender, 16)
            box(side * 104 - 10, -31, 20, 94, 0x6658e5, 10)
        }
        let mouth = 8 + 13 * abs(sin(t * 13))
        box(-20, 65 - mouth / 2, 40, mouth, dark, mouth / 2)
        box(-14, 65 - mouth / 2, 28, mouth / 3, white, 3)
    }
}

@main
private enum Tutorial {
    static let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    static let ffmpeg = URL(fileURLWithPath: CommandLine.arguments[2])

    static func encode(_ args: [String], feed: ((FileHandle) throws -> Void)? = nil) throws {
        let task = Process(), pipe = Pipe()
        task.executableURL = ffmpeg
        task.arguments = ["-v", "error", "-nostdin"] + args
        task.currentDirectoryURL = folder
        if feed != nil { task.standardInput = pipe }
        try task.run()
        if let feed {
            try feed(pipe.fileHandleForWriting)
            try pipe.fileHandleForWriting.close()
        }
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw RecError("FFmpeg could not generate the sample.") }
    }

    static func video(_ filename: String, width: Int, height: Int, draw: @escaping (Canvas, Double) -> Void) throws {
        let fps = 24
        let bitmap = CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let g = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: 4 * width, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: bitmap),
              let pixels = g.data else { throw RecError("Could not allocate the demo canvas.") }
        g.translateBy(x: 0, y: Double(height))
        g.scaleBy(x: 1, y: -1)
        try encode(["-f", "rawvideo", "-pix_fmt", "bgra", "-s", "\(width)x\(height)", "-r", String(fps),
                    "-i", "pipe:0", "-c:v", "libx264", "-preset", "veryfast", "-crf", "17", "-pix_fmt", "yuv420p", filename]) { input in
            for i in 0..<(fps * 8) {
                try autoreleasepool {
                    g.saveGState()
                    draw(Canvas(g: g), Double(i) / Double(fps))
                    g.restoreGState()
                    try input.write(contentsOf: Data(bytesNoCopy: pixels, count: 4 * width * height, deallocator: .none))
                }
            }
        }
    }

    static func synth(_ take: Int, melody: Bool) throws -> String {
        let name = "\(melody ? "keys" : "rhythm")-\(take).m4a"
        let notes = [349.23, 415.30, 523.25, 622.25, 698.46, 622.25, 523.25, 415.30]
        let rate = 24000
        var pcm = [Float](repeating: 0, count: rate * 8)
        for i in pcm.indices {
            let t = Double(i) / Double(rate)
            let step = Int(t * 4) % 16
            let beat = t.truncatingRemainder(dividingBy: 1)
            let sub = t.truncatingRemainder(dividingBy: 0.25)
            func tone(_ hz: Double, _ time: Double, _ decay: Double) -> Double {
                sin(2 * .pi * hz * time) * exp(-decay * time) * ease(time * 125)
            }
            var value = 0.0
            if melody {
                for hz in [174.61, 207.65, 261.63, 311.13] { value += 0.21 * keys(take, t) * tone(hz, beat, 3.0) }
            } else {
                value = 0.42 * tone(53, beat, 18)
                if lit(0, step, take, t) { value += 0.19 * tone(notes[step % 8], sub, 13) }
                if lit(2, step, take, t) { value += 0.26 * tone(87.31, sub, 12) }
            }
            pcm[i] = Float(value * ease((0.25 - sub) * 100))
        }
        try encode(["-f", "f32le", "-ar", String(rate), "-ac", "1", "-i", "pipe:0", "-c:a", "aac", name]) { input in
            try pcm.withUnsafeBytes { try input.write(contentsOf: Data($0)) }
        }
        return name
    }

    static func voice(_ take: Int) throws -> String? {
        guard ProcessInfo.processInfo.environment["RECREC_DEMO_NO_VOICE"] != "1" else { return nil }
        var inputs: [String] = []
        for (i, line) in lines[take].enumerated() {
            let path = folder.deletingLastPathComponent().appendingPathComponent("line-\(take)-\(i).aiff")
            let speech = Process()
            speech.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            speech.arguments = ["-v", "Samantha", "-r", "165", "-o", path.path, line]
            try speech.run()
            speech.waitUntilExit()
            let bytes = try? path.resourceValues(forKeys: [.fileSizeKey]).fileSize
            guard speech.terminationStatus == 0, (bytes ?? 0) > 8192 else { return nil }
            inputs += ["-i", path.path]
        }
        let name = "narration-\(take).m4a"
        let mix = "[0:a]adelay=280:all=1[a];[1:a]adelay=4100:all=1[b];[a][b]amix=inputs=2:normalize=0,apad,atrim=end=8"
        try encode(inputs + ["-filter_complex", mix, "-c:a", "aac", name])
        return name
    }

    static func main() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try video("presenter.mp4", width: 704, height: 396) { $0.presenter($1) }
        var project = Project(title: "Night Drive")
        for take in 0...1 {
            let filename = "screen-\(take).mp4"
            try video(filename, width: 1280, height: 720) { $0.screen(take, $1) }
            var audio: [AudioTrack] = []
            if let narration = try voice(take) {
                audio.append(AudioTrack(file: narration, name: "Narration"))
            } else {
                print("Using the instrumental demo with captions.")
            }
            audio.append(AudioTrack(file: try synth(take, melody: false), name: "Rhythm", volume: 0.45))
            audio.append(AudioTrack(file: try synth(take, melody: true), name: "Keys", volume: 0.55))
            let overlay = CameraOverlay(file: "presenter.mp4", x: 0.865, y: 0.72, size: 0.21)
            let cues = [Caption(start: 0.24, end: take == 0 ? 3.55 : 2.45, text: lines[take][0]),
                        Caption(start: 4.05, end: 7.54, text: lines[take][1])]
            project.clips.append(Clip(name: take == 0 ? "Build a pattern" : "Balance the mix", video: filename,
                                      duration: 8, camera: overlay, audio: audio,
                                      zooms: take == 0 ? [Zoom(start: 3.8, end: 7.1, x: 0.52, y: 0.52, scale: 1.45)] : [],
                                      captions: cues))
        }
        try project.save(in: folder)
    }
}
