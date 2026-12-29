import Foundation

public struct RecError: LocalizedError {
    public let errorDescription: String?
    public init(_ description: String) { errorDescription = description }
}

public struct TimeSpan: Codable, Equatable, Sendable {
    public var start, end: Double
    public init(start: Double, end: Double) { self.start = start; self.end = end }
}

public struct CameraMove: Codable, Equatable, Sendable {
    public var time, x, y: Double
    public init(time: Double, x: Double, y: Double) { self.time = time; self.x = x; self.y = y }
}

public struct CameraOverlay: Codable, Equatable, Sendable {
    public var file: String
    public var visible: Bool
    public var x, y, size: Double
    public var moves: [CameraMove]?
    public init(file: String, visible: Bool = true, x: Double = 0.84, y: Double = 0.83, size: Double = 0.26,
                moves: [CameraMove]? = nil) {
        self.file = file; self.visible = visible; self.x = x; self.y = y; self.size = size
        self.moves = moves
    }

    /// The camera shares the canvas's 16:9 aspect ratio. Its relative width
    /// and height are both `size`, including for older projects near the edges.
    public static func clampedCenter(_ coordinate: Double, size: Double) -> Double {
        min(1 - size / 2, max(size / 2, coordinate))
    }

    func fitted(_ move: CameraMove) -> CameraMove {
        CameraMove(time: move.time, x: Self.clampedCenter(move.x, size: size),
                   y: Self.clampedCenter(move.y, size: size))
    }

    public func position(at time: Double) -> CameraMove {
        fitted(moves?.last { $0.time <= time } ?? CameraMove(time: 0, x: x, y: y))
    }

    public mutating func place(x: Double, y: Double, at time: Double) {
        let x = Self.clampedCenter(x, size: size), y = Self.clampedCenter(y, size: size)
        if let index = moves?.lastIndex(where: { $0.time <= time }) {
            moves?[index].x = x; moves?[index].y = y
        } else {
            self.x = x; self.y = y
        }
    }

    public mutating func resize(to value: Double) {
        size = value
        x = Self.clampedCenter(x, size: size)
        y = Self.clampedCenter(y, size: size)
        moves = moves?.map(fitted)
    }
}

public struct AudioTrack: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var file, name: String
    public var volume, offset: Double
    public var muted: Bool
    public var silences: [TimeSpan]
    public init(id: UUID = UUID(), file: String, name: String, volume: Double = 1, offset: Double = 0,
                muted: Bool = false, silences: [TimeSpan] = []) {
        self.id = id; self.file = file; self.name = name; self.volume = volume
        self.offset = offset; self.muted = muted; self.silences = silences
    }
}

public struct Zoom: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var start, end, x, y, scale: Double
    public init(id: UUID = UUID(), start: Double, end: Double, x: Double = 0.5, y: Double = 0.5, scale: Double = 2) {
        self.id = id; self.start = start; self.end = end; self.x = x; self.y = y; self.scale = scale
    }
}

public struct Caption: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var start, end: Double
    public var text: String
    public init(id: UUID = UUID(), start: Double, end: Double, text: String) {
        self.id = id; self.start = start; self.end = end; self.text = text
    }
}

public struct Clip: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name, video: String
    public var duration, trimStart, trimEnd: Double
    public var camera: CameraOverlay?
    public var audio: [AudioTrack]
    public var zooms: [Zoom]
    public var captions: [Caption]
    public var length: Double { trimEnd - trimStart }
    public init(id: UUID = UUID(), name: String, video: String, duration: Double, trimStart: Double = 0,
                trimEnd: Double? = nil, camera: CameraOverlay? = nil, audio: [AudioTrack] = [],
                zooms: [Zoom] = [], captions: [Caption] = []) {
        self.id = id; self.name = name; self.video = video; self.duration = duration
        self.trimStart = trimStart; self.trimEnd = trimEnd ?? duration; self.camera = camera
        self.audio = audio; self.zooms = zooms; self.captions = captions
    }

    public func split(at point: Double) throws -> [Clip] {
        guard point - trimStart >= 0.1, trimEnd - point >= 0.1 else {
            throw RecError("Leave at least 0.1 seconds on each side of the split.")
        }
        var first = self, second = self
        first.trimEnd = point; second.trimStart = point
        second.id = UUID(); second.name += " (2)"
        return [first, second]
    }
}

public struct Project: Codable, Equatable, Sendable {
    public var version: Int = 1
    public var title: String
    public var clips: [Clip]
    public var duration: Double { clips.reduce(0) { $0 + $1.length } }
    public static let fileName = "project.json"
    public init(title: String, clips: [Clip] = []) { self.title = title; self.clips = clips }

    public static func read(from directory: URL) throws -> Project {
        let data = try Data(contentsOf: directory.appendingPathComponent(fileName))
        do {
            let project = try JSONDecoder().decode(Self.self, from: data)
            try project.validate(in: directory)
            return project
        } catch let error as DecodingError {
            throw RecError("Check project.json. \(error)")
        }
    }

    public func save(in directory: URL) throws {
        try validate(in: directory)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var data = try encoder.encode(self)
        data.append(10)
        try data.write(to: directory.appendingPathComponent(Self.fileName), options: .atomic)
    }

    public func validate(in directory: URL) throws {
        guard version == 1 else { throw RecError("Unsupported project version \(version).") }
        guard Set(clips.map(\.id)).count == clips.count else { throw RecError("Each clip needs a unique id.") }
        let root = directory.standardizedFileURL.resolvingSymlinksInPath().path
        for clip in clips {
            func check(_ valid: Bool, _ description: String) throws {
                if !valid { throw RecError("\(clip.name) — \(description)") }
            }
            func media(_ path: String) throws {
                let url = directory.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
                try check(!path.isEmpty && !path.hasPrefix("/") && !path.split(separator: "/").contains("..")
                          && url.path.hasPrefix(root + "/"), "Expected a file inside the project folder. Check \(path).")
                try check(FileManager.default.isReadableFile(atPath: url.path) &&
                          (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true, "Missing media file \(path).")
            }
            func times(_ start: Double, _ end: Double) -> Bool {
                start >= 0 && end > start && end <= clip.duration + 0.00001
            }
            try check(clip.duration <= Double(Int32.max / 30) && times(clip.trimStart, clip.trimEnd), "Invalid duration or trim points.")
            try media(clip.video)
            if let camera = clip.camera {
                try media(camera.file)
                try check((0...1).contains(camera.x) && (0...1).contains(camera.y) && (0.05...1).contains(camera.size),
                          "Camera coordinates must be 0–1 and size 0.05–1.")
                var previous = -1.0
                for move in camera.moves ?? [] {
                    try check(move.time > previous && (0...clip.duration).contains(move.time)
                              && (0...1).contains(move.x) && (0...1).contains(move.y),
                              "Check camera movement times, order and position.")
                    previous = move.time
                }
            }
            try check(Set(clip.audio.map(\.id)).count == clip.audio.count && Set(clip.zooms.map(\.id)).count == clip.zooms.count &&
                      Set(clip.captions.map(\.id)).count == clip.captions.count, "Duplicate IDs within a track list.")
            for track in clip.audio {
                try media(track.file)
                try check((0...4).contains(track.volume) && abs(track.offset) <= Double(Int32.max / 30), "Check the gain (0–4) and delay for \(track.name).")
                try check(track.silences.allSatisfy { times($0.start, $0.end) }, "Invalid silence range on \(track.name).")
            }
            for zoom in clip.zooms {
                try check(times(zoom.start, zoom.end) && (1...6).contains(zoom.scale)
                          && (0...1).contains(zoom.x) && (0...1).contains(zoom.y), "Check zoom timing, coordinates or scale (1–6).")
            }
            try check(clip.captions.allSatisfy { times($0.start, $0.end) }, "Caption times must be within the original recording.")
        }
    }

    public var timelineCaptions: [Caption] {
        var result = [Caption](), offset = 0.0
        for clip in clips {
            for var caption in clip.captions.sorted(by: { $0.start < $1.start }) {
                let start = max(caption.start, clip.trimStart), end = min(caption.end, clip.trimEnd)
                guard end > start, !caption.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                caption.start = start - clip.trimStart + offset
                caption.end = end - clip.trimStart + offset
                result.append(caption)
            }
            offset += clip.length
        }
        return result
    }

    public var srt: String {
        func timestamp(_ time: Double) -> String {
            let ms = Int((time * 1000).rounded())
            return String(format: "%02d:%02d:%02d,%03d", ms / 3600000, (ms / 60000) % 60, (ms / 1000) % 60, ms % 1000)
        }
        return timelineCaptions.enumerated().map { i, c in
            "\(i + 1)\n\(timestamp(c.start)) --> \(timestamp(c.end))\n\(c.text.trimmingCharacters(in: .whitespacesAndNewlines))\n"
        }.joined(separator: "\n")
    }
    public var transcript: String { timelineCaptions.map(\.text).joined(separator: "\n") }
}
