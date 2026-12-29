import AnySpeechRecognizer
import AVFoundation
import Darwin
import Foundation

private struct HelperError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

@main struct Command {
    static func main() async {
        signal(SIGTERM, SIG_IGN)
        let operation = Task { try await run(Array(CommandLine.arguments.dropFirst())) }
        let termination = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .global())
        termination.setEventHandler { operation.cancel() }
        termination.activate()
        defer { termination.cancel() }
        do {
            try await operation.value
        } catch {
            if operation.isCancelled || error is CancellationError { exit(130) }
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    static func run(_ arguments: [String]) async throws {
        // File mode only. Volatile or fast results would require a second, live encoder.
        let transcriber = SpeechTranscriber(model: ParakeetSpeechModel(variant: .unified),
                                            reportingOptions: [], attributeOptions: [.audioTimeRange])
        let status = await AssetInventory.status(forModules: [transcriber])
        if arguments == ["status"] {
            switch status {
            case .installed: print("installed")
            case .supported, .downloading: print("missing")
            default: print("unsupported")
            }
            return
        }
        guard arguments == ["install"] || (arguments.count == 2 && arguments[0] == "transcribe") else {
            throw HelperError("Usage: recrec-parakeet status | install | transcribe <local file>")
        }
        guard status != .unsupported else { throw HelperError("Parakeet Unified requires Apple silicon.") }
        try Task.checkCancellation()
        if arguments == ["install"] {
            try await install(transcriber)
            return
        }
        guard status == .installed else { throw HelperError("Download Parakeet Unified in RecRec before transcribing.") }
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: arguments[1]))
        let captions = try await transcribe(file, using: transcriber)
        try Task.checkCancellation()
        var data = try JSONEncoder().encode(captions)
        data.append(10)
        FileHandle.standardOutput.write(data)
    }

    private static func install(_ transcriber: SpeechTranscriber) async throws {
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await withThrowingTaskGroup(of: Void.self) { tasks in
                tasks.addTask { try await request.downloadAndInstall() }
                tasks.addTask {
                    while true {
                        try Task.checkCancellation()
                        let progress = min(0.999, max(0.0, request.progress.fractionCompleted))
                        FileHandle.standardOutput.write(Data("\(progress)\n".utf8))
                        try await Task.sleep(for: .milliseconds(300))
                    }
                }
                defer { tasks.cancelAll() }
                _ = try await tasks.next()
            }
        }
        try Task.checkCancellation()
        guard await AssetInventory.status(forModules: [transcriber]) == .installed else {
            throw HelperError("Parakeet Unified did not finish installing. Try the download again.")
        }
        FileHandle.standardOutput.write(Data("1.0\n".utf8))
    }

    private static func transcribe(_ file: AVAudioFile, using transcriber: SpeechTranscriber) async throws -> [Caption] {
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        return try await withTaskCancellationHandler {
            do {
                try await analyzer.prepareToAnalyze(in: file.processingFormat)
                async let captions = collect(transcriber)
                if let end = try await analyzer.analyzeSequence(from: file) {
                    try await analyzer.finalizeAndFinish(through: end)
                } else {
                    try await analyzer.finalizeAndFinishThroughEndOfInput()
                }
                return try await captions
            } catch {
                await analyzer.cancelAndFinishNow()
                throw error
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    private static func collect(_ transcriber: SpeechTranscriber) async throws -> [Caption] {
        var captions = [Caption]()
        for try await result in transcriber.results where result.isFinal {
            try Task.checkCancellation()
            captions += Caption.phrases(result.text, fallback: result.range)
        }
        return captions
    }
}
