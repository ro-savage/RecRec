import Foundation
import RecCore

enum SpeechEngine: String, CaseIterable, Identifiable, Sendable {
    case apple = "Apple Speech"
    case parakeet = "Parakeet Unified"
    case whisper = "Whisper"
    var id: String { rawValue }
}

enum ModelState: Equatable, Sendable {
    case installed, needsDownload, unavailable(String)
}

/// Checking availability or transcribing must never trigger a model download.
/// Each job runs exclusively on the engine the user chose.
@MainActor struct FileTranscriber {
    typealias Recognize = (URL, Locale) async throws -> [Caption]
    var appleStatus: (Locale) async -> AppleTranscript.Availability = AppleTranscript.availability
    var parakeetStatus: () async throws -> ModelState = ParakeetTranscript.availability
    var hasWhisper: (Locale) -> Bool = WhisperTranscript.supports
    var apple: Recognize = AppleTranscript.transcribe
    var parakeet: Recognize = ParakeetTranscript.transcribe
    var whisper: Recognize = WhisperTranscript.transcribe

    func status(of engine: SpeechEngine, locale: Locale) async throws -> ModelState {
        switch engine {
        case .apple:
            switch await appleStatus(locale) {
            case .installed: return .installed
            case .needsDownload: return .needsDownload
            case .unavailable: return .unavailable("Apple Speech needs macOS 26 and a supported language.")
            }
        case .parakeet:
            guard locale.language.languageCode?.identifier == "en" else {
                return .unavailable("English only. Select an English language to use Parakeet.")
            }
            return try await parakeetStatus()
        case .whisper:
            if hasWhisper(locale) { return .installed }
            guard WhisperTranscript.runtimeAvailable else { return .unavailable("Whisper requires FFmpeg and whisper-cli.") }
            if WhisperTranscript.Models.local.override != nil {
                return .unavailable("The configured Whisper model is missing or incompatible with this language.")
            }
            return .needsDownload
        }
    }

    func run(_ url: URL, locale: Locale, engine: SpeechEngine, using: (SpeechEngine) -> Void) async throws -> [Caption] {
        try Task.checkCancellation()
        let state = try await status(of: engine, locale: locale)
        try Task.checkCancellation()
        switch state {
        case .needsDownload:
            throw RecError("Open Models and download \(engine.rawValue) for this language first.")
        case .unavailable(let reason):
            throw RecError(reason)
        case .installed: break
        }
        using(engine)
        switch engine {
        case .apple: return try await apple(url, locale)
        case .parakeet: return try await parakeet(url, locale)
        case .whisper: return try await whisper(url, locale)
        }
    }
}
