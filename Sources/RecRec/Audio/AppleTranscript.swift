import AVFoundation
import RecCore
import Speech

/// File-only transcription with Apple's on-device model. Asset installation
/// is a separate user action and is never triggered from availability or decode.
@MainActor enum AppleTranscript {
    enum Availability: Equatable { case installed, needsDownload, unavailable }

    static func availability(locale: Locale) async -> Availability {
        await resolve(locale)?.state ?? .unavailable
    }

    private static func resolve(_ locale: Locale) async -> (locale: Locale, state: Availability)? {
        guard #available(macOS 26.0, *), SpeechTranscriber.isAvailable,
              let match = await SpeechTranscriber.supportedLocale(equivalentTo: locale) else { return nil }

        // An already usable system model can appear as merely "supported" in
        // AssetInventory. Check the transcriber's installed locales first.
        let installed = await SpeechTranscriber.installedLocales
        if installed.contains(where: { $0.identifier(.bcp47) == match.identifier(.bcp47) }) {
            return (match, .installed)
        }
        switch await AssetInventory.status(forModules: [module(for: match)]) {
        case .installed: return (match, .installed)
        case .supported, .downloading: return (match, .needsDownload)
        default: return nil
        }
    }

    static func install(locale: Locale) async throws {
        guard #available(macOS 26.0, *), let match = await resolve(locale) else {
            throw RecError("Apple transcription is unavailable for this language on this Mac.")
        }
        guard match.state != .installed else { return }
        try Task.checkCancellation()
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module(for: match.locale)]) {
            try await request.downloadAndInstall()
        }
        guard await availability(locale: match.locale) == .installed else {
            throw RecError("Apple’s speech model is not ready. Try again later or choose another model.")
        }
    }

    @available(macOS 26.0, *)
    private static func module(for locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [],
                          attributeOptions: [.audioTimeRange])
    }

    static func transcribe(url: URL, locale: Locale) async throws -> [Caption] {
        try Task.checkCancellation()
        guard url.isFileURL, FileManager.default.isReadableFile(atPath: url.path) else {
            throw RecError("Select a readable local recording to transcribe.")
        }
        guard #available(macOS 26.0, *), let match = await resolve(locale), match.state == .installed else {
            throw RecError("No installed Apple model is available for this language. Install it from Models or choose another engine.")
        }

        let audio = try AVAudioFile(forReading: url)
        let transcriber = module(for: match.locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        return try await withTaskCancellationHandler {
            async let captions = collect(transcriber)
            do {
                try Task.checkCancellation()
                guard let end = try await analyzer.analyzeSequence(from: audio) else {
                    await analyzer.cancelAndFinishNow()
                    return []
                }
                try await analyzer.finalizeAndFinish(through: end)
                return try await captions
            } catch {
                await analyzer.cancelAndFinishNow()
                throw error
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
    }

    @available(macOS 26.0, *)
    private nonisolated static func collect(_ transcriber: SpeechTranscriber) async throws -> [Caption] {
        var captions = [Caption]()
        for try await result in transcriber.results {
            try Task.checkCancellation()
            captions += phrases(result.text, fallback: result.range)
        }
        return captions
    }

    /// Preserve the engine's punctuation and whitespace, including scripts
    /// without spaces. Break at pauses and cap long phrases at word boundaries.
    @available(macOS 26.0, *)
    nonisolated static func phrases(_ text: AttributedString, fallback: CMTimeRange) -> [Caption] {
        var output = [Caption]()
        var phrase = ""
        var start: Double?
        var end = 0.0
        func flush() {
            let value = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            let from = max(0, start ?? fallback.start.seconds)
            let to = start == nil ? fallback.end.seconds : end
            if !value.isEmpty, from.isFinite, to.isFinite, to > from {
                output.append(Caption(start: from, end: to, text: value))
            }
            phrase = ""
            start = nil
        }
        for run in text.runs {
            let value = String(text[run.range].characters)
            if let range = run.audioTimeRange, range.start.isNumeric, range.end.isNumeric {
                let from = range.start.seconds
                let to = range.end.seconds
                if let first = start, from >= end,
                   from - end > 0.75 || to - first > 4 || phrase.count + value.count > 58 {
                    flush()
                }
                start = start ?? from
                end = max(end, to)
            }
            phrase += value
        }
        flush()
        return output
    }
}
