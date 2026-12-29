import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers

extension RenderOptions {
    /// Emit one variable-rate stream of transparent PNGs instead of hundreds of
    /// simultaneous overlay filters. All filenames are generated here. Caption
    /// text goes only to CoreText, never to the FFmpeg parser or a shell.
    func captionSequence(
        _ captions: [Caption], in temp: URL, checkCancellation: () throws -> Void
    ) throws -> URL {
        let points = OverlayCue.changes(for: captions.map { TimeSpan(start: $0.start, end: $0.end) })
        var written = Set<String>()
        var script = "ffconcat version 1.0\n"
        for (index, point) in points.enumerated() {
            try checkCancellation()
            let current = point.index
            let file = "cue\(current ?? -1).png"
            if written.insert(file).inserted {
                try autoreleasepool {
                    try drawCaption(current.map { captions[$0].text } ?? "", to: temp.appendingPathComponent(file))
                }
            }
            script += "file \(file)\noption framerate 30\n"
            if index + 1 < points.count {
                script += "duration \(Double(points[index + 1].frame - point.frame) / 30)\n"
            }
        }
        let url = temp.appendingPathComponent("captions.ffconcat")
        try script.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private func drawCaption(_ text: String, to file: URL) throws {
        let h = CGFloat(height), w = CGFloat(width)
        let strip = CGFloat(Int(h * 0.13) * 2)
        guard let context = CGContext(
            data: nil, width: width, height: Int(strip), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { throw RecError("Could not allocate a caption image.") }
        if !text.isEmpty {
            var size = h * 0.044
            var rows: [(CTLine, CGFloat)] = []
            let padding = h * 0.011
            while true {
                rows.removeAll(keepingCapacity: true)
                let attributed = NSAttributedString(string: text, attributes: [
                    .font: NSFont.systemFont(ofSize: size, weight: .semibold),
                    .foregroundColor: NSColor.white
                ])
                let typesetter = CTTypesetterCreateWithAttributedString(attributed)
                var start = 0
                while start < attributed.length {
                    let count = CTTypesetterSuggestLineBreak(typesetter, start, w * 0.84)
                    guard count > 0 else { break }
                    let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
                    rows.append((line, CTLineGetTypographicBounds(line, nil, nil, nil) - CTLineGetTrailingWhitespaceWidth(line)))
                    start += count
                }
                if 2 * padding + CGFloat(rows.count) * size * 1.22 <= strip { break }
                size *= 0.9
                guard size > 6 else { throw RecError("A caption is too long to display. Split it into shorter cues.") }
            }
            let lineHeight = size * 1.22
            let boxWidth = (rows.map { $0.1 }.max() ?? 0) + 2 * 0.023 * h
            let boxHeight = lineHeight * CGFloat(rows.count) + 2 * padding
            let rect = CGRect(x: (w - boxWidth) / 2, y: 0, width: boxWidth, height: boxHeight)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: h * 0.012, cornerHeight: h * 0.012, transform: nil))
            context.setFillColor(gray: 0, alpha: 0.77)
            context.fillPath()
            for (i, row) in rows.reversed().enumerated() {
                context.textPosition = CGPoint(x: (w - row.1) / 2, y: padding + CGFloat(i) * lineHeight + 0.29 * size)
                CTLineDraw(row.0, context)
            }
        }
        guard let image = context.makeImage(),
              let output = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { throw RecError("Could not create a caption image.") }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw RecError("Could not write a caption image.") }
    }
}
