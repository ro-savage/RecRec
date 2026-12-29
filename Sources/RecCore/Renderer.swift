import Foundation

public struct RenderOptions: Sendable {
    public var height: Int
    public var quality: String
    public var burnCaptions: Bool

    public init(height: Int = 1080, quality: String = "balanced", burnCaptions: Bool = true) {
        self.height = height
        self.quality = quality
        self.burnCaptions = burnCaptions
    }

    var width: Int { height * 16 / 9 }

    func codecArguments(for ext: String) throws -> [String] {
        guard [720, 1080, 1440, 2160].contains(height) else {
            throw RecError("Choose a height of 720, 1080, 1440 or 2160.")
        }
        guard let q = ["compact", "balanced", "high"].firstIndex(of: quality) else {
            throw RecError("Choose compact, balanced or high quality.")
        }
        let aac = ["-c:a", "aac", "-b:a", ["96k", "160k", "224k"][q], "-movflags", "+faststart"]
        switch ext {
        case "mp4":
            return ["-c:v", "libx264", "-crf", String([27, 21, 16][q]), "-preset", "veryfast"] + aac
        case "mov":
            return ["-c:v", "libx265", "-tag:v", "hvc1", "-crf", String([30, 24, 19][q]),
                    "-preset", "veryfast", "-x265-params", "log-level=error"] + aac
        case "webm":
            return ["-c:v", "libvpx-vp9", "-b:v", "0", "-crf", String([37, 30, 23][q]),
                    "-row-mt", "1", "-cpu-used", "4", "-c:a", "libopus", "-b:a", ["80k", "128k", "192k"][q]]
        default:
            throw RecError("Use an .mp4, .mov or .webm output filename.")
        }
    }
}

/// A renderer handles one export at a time. Progress runs on a background queue.
public final class Renderer: @unchecked Sendable {
    private let lock = NSLock()
    private var active = false
    private var cancelled = false
    private var process: Process?

    public init() {}

    public func cancel() {
        lock.withLock {
            cancelled = true
            if let process, process.isRunning { process.terminate() }
        }
    }

    private func checkCancellation() throws {
        if lock.withLock({ cancelled }) { throw CancellationError() }
    }

    public func render(
        _ project: Project, in directory: URL, to output: URL,
        options: RenderOptions = RenderOptions(), progress: @escaping (Double) -> Void = { _ in }
    ) async throws {
        try lock.withLock {
            guard !active else { throw RecError("An export is already running.") }
            active = true
            cancelled = false
        }
        defer { lock.withLock { active = false; process = nil } }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result {
                        try self.export(project, directory, output, options, progress)
                    })
                }
            }
        } onCancel: {
            self.cancel()
        }
    }

    // A command launched from Contents/MacOS may not have the same main
    // bundle as the GUI. Resolve both helpers relative to the actual binary.
    static func bundledTool(_ name: String, executable: URL?) -> URL? {
        guard let mac = executable?.deletingLastPathComponent(),
              mac.lastPathComponent == "MacOS",
              mac.deletingLastPathComponent().lastPathComponent == "Contents",
              mac.deletingLastPathComponent().deletingLastPathComponent().pathExtension == "app"
        else { return nil }
        return mac.appendingPathComponent(name)
    }

    public static func executable(named name: String) -> URL? {
        #if arch(arm64)
        if (name == "ffmpeg" || name == "whisper-cli"),
           let helper = bundledTool(name, executable: Bundle.main.executableURL) {
            return FileManager.default.isExecutableFile(atPath: helper.path) ? helper : nil
        }
        #endif
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let dirs = ["/opt/homebrew/bin", "/usr/local/bin"] + path.split(separator: ":").map(String.init)
        let programs = [Bundle.main.url(forAuxiliaryExecutable: name)].compactMap { $0 }
            + dirs.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0).appendingPathComponent(name) }
        return programs.first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private func export(
        _ project: Project, _ directory: URL, _ output: URL, _ options: RenderOptions,
        _ progress: (Double) -> Void
    ) throws {
        try checkCancellation()
        try project.validate(in: directory)
        guard !project.clips.isEmpty else { throw RecError("Add a clip before exporting.") }
        guard output.isFileURL, directory.isFileURL else { throw RecError("Choose a local export location.") }
        let ext = output.pathExtension.lowercased()
        let codecs = try options.codecArguments(for: ext)
        guard let ffmpeg = Self.executable(named: "ffmpeg") else {
            throw RecError("FFmpeg is missing. Reinstall RecRec or install FFmpeg for a standalone development build.")
        }
        let files = FileManager.default
        let replacing = files.fileExists(atPath: output.path)
        if replacing {
            let target = try output.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileResourceIdentifierKey])
            guard target.isRegularFile == true, target.isSymbolicLink != true else {
                throw RecError("Choose a regular file as the export destination.")
            }
            // Resolve aliases by identity as well as path on case-insensitive volumes.
            for clip in project.clips {
                let media = [clip.video] + [clip.camera?.file].compactMap { $0 } + clip.audio.map(\.file)
                for path in media {
                    let source = directory.appendingPathComponent(path).resolvingSymlinksInPath()
                    let id = try source.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
                    if source == output.resolvingSymlinksInPath() || id?.isEqual(target.fileResourceIdentifier) == true {
                        throw RecError("The output would overwrite project media. Choose a different filename.")
                    }
                }
            }
        }

        // Stage beside the destination for atomic replacement. A failed or cancelled
        // export must leave an existing good movie untouched.
        let temp = output.deletingLastPathComponent().appendingPathComponent(".recrec-\(UUID())", isDirectory: true)
        try files.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: temp) }
        let movie = temp.appendingPathComponent("export.\(ext)")
        var graph = RenderGraph(directory: directory, options: options)
        let inputs = try graph.build(project, temp: temp, checkCancellation: checkCancellation)
        try checkCancellation()
        let task = Process()
        task.executableURL = ffmpeg
        task.arguments = [
            "-nostdin", "-nostats", "-hide_banner", "-loglevel", "error",
            "-abort_on", "empty_output_stream", "-progress", "pipe:1"
        ] + inputs + codecs + ["-map_metadata", "-1", "-map_chapters", "-1",
                               "-pix_fmt", "yuv420p", "-fps_mode", "cfr", "-r", "30", movie.path]
        let log = temp.appendingPathComponent("ffmpeg.log")
        try Data().write(to: log)
        let errors = try FileHandle(forWritingTo: log)
        defer { try? errors.close() }
        task.standardError = errors
        let pipe = Pipe()
        task.standardOutput = pipe
        try lock.withLock {
            if cancelled { throw CancellationError() }
            try task.run()
            process = task
        }
        var pending = ""
        var last = 0.0
        while true {
            let bytes = pipe.fileHandleForReading.availableData
            if bytes.isEmpty { break }
            pending += String(decoding: bytes, as: UTF8.self)
            while let newline = pending.firstIndex(of: "\n") {
                let line = pending[..<newline]
                if line.hasPrefix("out_time_us="), let us = Double(line.dropFirst("out_time_us=".count)) {
                    let fraction = min(0.999, us / 1_000_000 / project.duration)
                    if fraction > last { progress(fraction); last = fraction }
                }
                pending.removeSubrange(...newline)
            }
        }
        task.waitUntilExit()
        try checkCancellation()
        guard task.terminationStatus == 0 else {
            let details = (try? String(contentsOf: log, encoding: .utf8))?.suffix(2000) ?? ""
            throw RecError("FFmpeg failed with exit code \(task.terminationStatus).\n\(details)")
        }
        if replacing {
            _ = try files.replaceItemAt(output, withItemAt: movie)
        } else {
            try files.moveItem(at: movie, to: output)
        }
        progress(1)
    }
}
