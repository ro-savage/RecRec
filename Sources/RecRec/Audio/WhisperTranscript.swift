import Foundation
import RecCore

/// Runs only on a completed local file. Audio never leaves the machine.
struct WhisperTranscript: Sendable {
    let cli: URL
    let ffmpeg: URL
    let model: URL
    let language: String

    struct Models {
        var override: URL? = nil
        let installed: [URL]
        let english: URL?
        let multilingual: URL?

        func forLanguage(_ code: String) -> URL? {
            func compatible(_ file: URL) -> Bool {
                let name = file.lastPathComponent.lowercased()
                return code == "en" || !(name.contains(".en.") || name.contains(".en-"))
            }
            if let override { return compatible(override) ? override : nil }
            if let userModel = installed.first(where: compatible) { return userModel }
            if code == "en", let english { return english }
            return multilingual
        }

        static var directory: URL {
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/RecRec/Models", isDirectory: true)
        }

        static var local: Models {
            let files = FileManager.default
            let installed = (try? files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            let override = ProcessInfo.processInfo.environment["RECREC_WHISPER_MODEL"]
            let prepared = Bundle.main.bundleURL.deletingLastPathComponent()
                .appendingPathComponent("RecRec Models", isDirectory: true)
            func preparedModel(_ name: String) -> URL? {
                let path = prepared.appendingPathComponent(name + ".bin")
                return files.isReadableFile(atPath: path.path) ? path : nil
            }
            return Models(
                override: override.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) },
                installed: installed.filter {
                    $0.lastPathComponent.hasPrefix("ggml-") && $0.pathExtension == "bin" && files.isReadableFile(atPath: $0.path)
                }.sorted { $0.lastPathComponent < $1.lastPathComponent },
                english: preparedModel("ggml-base.en"),
                multilingual: preparedModel("ggml-base")
            )
        }
    }

    static var runtimeAvailable: Bool {
        Renderer.executable(named: "whisper-cli") != nil && Renderer.executable(named: "ffmpeg") != nil
    }

    static func downloadLabel(locale: Locale) -> String {
        let model = WhisperDownload.model(for: locale)
        return model.fileName == "ggml-base.en.bin" ? "Download Base.en · 148 MB" : "Download Base · 148 MB"
    }

    /// Called only from an explicit Download action. Never fetch assets while
    /// checking availability, entering the editor or transcribing a take.
    static func install(locale: Locale, progress: @escaping @Sendable (Double) -> Void) async throws {
        try Task.checkCancellation()
        guard runtimeAvailable else { throw RecError("Whisper needs whisper-cli and FFmpeg to run.") }
        if supports(locale: locale) { progress(1); return }
        guard Models.local.override == nil else {
            throw RecError("The RECREC_WHISPER_MODEL override is missing or incompatible with this language. Check the path or unset the override.")
        }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        try await WhisperDownload.model(for: locale).install(in: Models.directory, session: session, progress: progress)
    }

    static func supports(locale: Locale) -> Bool {
        (try? recognizer(for: locale)) != nil
    }

    private static func recognizer(for locale: Locale) throws -> Self {
        guard let cli = Renderer.executable(named: "whisper-cli"), let ffmpeg = Renderer.executable(named: "ffmpeg") else {
            throw RecError("Local transcription needs whisper-cli and FFmpeg. Run scripts/prepare-whisper.sh and rebuild RecRec, or install whisper-cpp and ffmpeg with Homebrew.")
        }
        let language = locale.language.languageCode?.identifier ?? "auto"
        guard let model = Models.local.forLanguage(language), FileManager.default.isReadableFile(atPath: model.path) else {
            throw RecError("No compatible Whisper model was found. Download one in Models or check RECREC_WHISPER_MODEL.")
        }
        return Self(cli: cli, ffmpeg: ffmpeg, model: model, language: language)
    }

    static func transcribe(url: URL, locale: Locale) async throws -> [Caption] {
        try await recognizer(for: locale).decode(url)
    }

    func decode(_ url: URL) async throws -> [Caption] {
        guard url.isFileURL, FileManager.default.isReadableFile(atPath: url.path) else {
            throw RecError("Select a readable local recording to transcribe.")
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("RecRec-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let wav = folder.appendingPathComponent("sound.wav")
        let output = folder.appendingPathComponent("captions")
        let log = folder.appendingPathComponent("process.log")
        try await run(ffmpeg, ["-nostdin", "-hide_banner", "-loglevel", "error", "-protocol_whitelist", "file",
                               "-i", url.path, "-map", "0:a:0", "-ar", "16000", "-ac", "1", "-c:a", "pcm_s16le", wav.path], log)
        try await run(cli, ["-ng", "-m", model.path, "-l", language, "-f", wav.path, "-np", "-oj", "-of", output.path,
                            "-ml", "58", "-sow"], log)
        let json = try Data(contentsOf: output.appendingPathExtension("json"))
        return try Self.parse(json)
    }

    static func parse(_ json: Data) throws -> [Caption] {
        struct Result: Decodable {
            struct Phrase: Decodable {
                struct Times: Decodable { let from, to: Double }
                let offsets: Times
                let text: String
            }
            let transcription: [Phrase]
        }
        return try JSONDecoder().decode(Result.self, from: json).transcription.compactMap { item in
            let start = max(0, item.offsets.from / 1000)
            let end = item.offsets.to / 1000
            let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard end > start, !text.isEmpty, text != "[BLANK_AUDIO]" else { return nil }
            return Caption(start: start, end: end, text: text)
        }
    }

    private func run(_ executable: URL, _ arguments: [String], _ log: URL) async throws {
        try Task.checkCancellation()
        let task = Process()
        task.executableURL = executable
        task.arguments = arguments
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        try Data().write(to: log)
        let errors = try FileHandle(forWritingTo: log)
        defer { try? errors.close() }
        task.standardError = errors
        try task.run()
        do {
            while task.isRunning {
                try await Task.sleep(for: .milliseconds(50))
            }
        } catch {
            if task.isRunning { task.terminate() }
            throw error
        }
        guard task.terminationStatus == 0 else {
            let details = (try? String(contentsOf: log, encoding: .utf8))?.suffix(300) ?? ""
            throw RecError("\(executable.lastPathComponent) failed. \(details)")
        }
    }
}
