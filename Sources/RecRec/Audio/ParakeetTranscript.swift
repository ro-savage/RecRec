import Foundation
import RecCore

/// Isolate the macOS 26+ Core ML runtime so the recorder can still run on macOS 15.
struct ParakeetTranscript: Sendable {
    let executable: URL
    let modelHome: URL

    static var bundled: Self? {
        #if arch(arm64)
        if #available(macOS 26, *),
           let url = Bundle.main.url(forAuxiliaryExecutable: "recrec-parakeet"),
           FileManager.default.isExecutableFile(atPath: url.path) {
            let home = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/RecRec/Models/Parakeet", isDirectory: true)
            return Self(executable: url, modelHome: home)
        }
        #endif
        return nil
    }

    static func availability() async throws -> ModelState {
        guard let helper = bundled else {
            return .unavailable("Requires Apple silicon, macOS 26 and the Parakeet helper.")
        }
        return try await helper.status()
    }

    static func install(progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let helper = bundled else { throw RecError("Parakeet is unavailable on this Mac.") }
        _ = try await helper.run(["install"], progress: progress)
        guard try await helper.status() == .installed else {
            throw RecError("The Parakeet download did not finish. Retry to complete the installation.")
        }
    }

    static func transcribe(url: URL, locale: Locale) async throws -> [Caption] {
        guard locale.language.languageCode?.identifier == "en" else {
            throw RecError("Parakeet Unified supports English. Choose an English language or a different engine.")
        }
        guard let helper = bundled else { throw RecError("Parakeet is unavailable on this Mac.") }
        guard url.isFileURL, FileManager.default.isReadableFile(atPath: url.path) else {
            throw RecError("Choose a readable audio or video file.")
        }
        return try parse(try await helper.run(["transcribe", url.path]))
    }

    func status() async throws -> ModelState {
        let reply = try await run(["status"])
        switch String(decoding: reply, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) {
        case "installed": return .installed
        case "missing": return .needsDownload
        case "unsupported": return .unavailable("This Mac does not support Parakeet Unified.")
        default: throw RecError("Could not determine the Parakeet installation status.")
        }
    }

    static func parse(_ data: Data) throws -> [Caption] {
        struct Phrase: Decodable { let start: Double; let end: Double; let text: String }
        return try JSONDecoder().decode([Phrase].self, from: data).compactMap { value in
            let text = value.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, value.end > max(0, value.start) else { return nil }
            return Caption(start: max(0, value.start), end: value.end, text: text)
        }
    }

    /// Only 'install' can access the model repository. Keep credentials and
    /// unrelated cache settings out of the helper's environment.
    private func run(_ arguments: [String], progress: (@Sendable (Double) -> Void)? = nil) async throws -> Data {
        try Task.checkCancellation()
        let files = FileManager.default
        let temp = files.temporaryDirectory.appendingPathComponent("RecRec-\(UUID())", isDirectory: true)
        try files.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: temp) }
        let out = temp.appendingPathComponent("result")
        let err = temp.appendingPathComponent("diagnostics")
        try Data().write(to: out)
        try Data().write(to: err)
        let output = try FileHandle(forWritingTo: out)
        let errors = try FileHandle(forWritingTo: err)
        defer { try? output.close(); try? errors.close() }
        let task = Process()
        task.executableURL = executable
        task.arguments = arguments
        task.environment = [
            "HOME": files.homeDirectoryForCurrentUser.path,
            "TMPDIR": files.temporaryDirectory.path,
            "HF_HOME": modelHome.path,
            "HF_HUB_DISABLE_IMPLICIT_TOKEN": "1",
            "HF_HUB_OFFLINE": progress == nil ? "1" : "0"
        ]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = output
        task.standardError = errors
        try task.run()
        do {
            var last = -1.0
            while task.isRunning {
                try await Task.sleep(for: .milliseconds(160))
                if let progress, let line = try String(contentsOf: out, encoding: .utf8).split(separator: "\n").last,
                   let fraction = Double(line), (0...1).contains(fraction), fraction > last {
                    last = fraction
                    progress(fraction)
                }
            }
            try Task.checkCancellation()
        } catch {
            if task.isRunning { task.terminate(); task.waitUntilExit() }
            throw error
        }
        guard task.terminationStatus == 0 else {
            let details = try String(contentsOf: err, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
            throw RecError(details.isEmpty ? "The Parakeet helper stopped unexpectedly." : String(details.suffix(450)))
        }
        return try Data(contentsOf: out)
    }
}
