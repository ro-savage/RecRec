import SwiftUI

extension Studio {
    func openModels() {
        guard !locked else { return }
        player.pause()
        modelsShown = true
    }

    func selectEngine(_ engine: SpeechEngine) {
        speechEngine = engine
        UserDefaults.standard.set(engine.rawValue, forKey: "speechEngine")
        modelsShown = false
    }
}

struct SpeechModelsSheet: View {
    @ObservedObject var studio: Studio
    @State private var states: [SpeechEngine: ModelState] = [:]
    @State private var downloading: SpeechEngine?
    @State private var fraction = 0.0
    @State private var operation: Task<Void, Never>?
    @State private var downloadID: UUID?
    @State private var problem: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Transcription models").font(.title2.bold())
                Text("Saved audio stays on this Mac. Downloads are optional.").foregroundStyle(.secondary)
            }
            HStack {
                Text("Language").foregroundStyle(.secondary)
                Spacer()
                Text(Locale.current.localizedString(forIdentifier: studio.localeID) ?? studio.localeID).fontWeight(.medium)
            }
            VStack(spacing: 10) {
                ForEach(SpeechEngine.allCases) { engine in
                    row(engine)
                }
            }
            if let problem {
                Text(problem).foregroundStyle(Color.coral).font(.callout)
                    .lineLimit(4).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            HStack {
                Text("Downloads come from Apple or Hugging Face.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Done") { studio.modelsShown = false }.keyboardShortcut(.defaultAction)
                    .disabled(downloading != nil)
            }
        }
        .padding(24).frame(width: 554).background(Color.panel)
        .interactiveDismissDisabled(downloading != nil)
        .task {
            for engine in SpeechEngine.allCases {
                if Task.isCancelled { return }
                await refresh(engine)
            }
        }
    }

    @ViewBuilder private func row(_ engine: SpeechEngine) -> some View {
        let selected = studio.speechEngine == engine
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "waveform")
                    .font(.title2).foregroundStyle(selected ? Color.minty : Color.periwinkle)
                    .frame(width: 25)
                VStack(alignment: .leading, spacing: 3) {
                    Text(engine.rawValue).font(.headline)
                    Text(detail(engine)).font(.caption).foregroundStyle(.secondary)
                    if engine == .parakeet {
                        Link("NVIDIA Open Model License", destination: URL(string: "https://www.nvidia.com/en-us/agreements/enterprise-software/nvidia-open-model-license/")!)
                            .font(.caption).foregroundStyle(Color.periwinkle)
                    }
                }
                Spacer(minLength: 4)
                action(engine, selected: selected)
            }
            if downloading == engine {
                HStack(spacing: 12) {
                    if engine == .apple || fraction == 0 {
                        ProgressView().progressViewStyle(.linear)
                    } else {
                        ProgressView(value: fraction).progressViewStyle(.linear)
                        Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
                    }
                    Text(fraction >= 0.99 ? "Verifying…" : "Downloading…").font(.caption)
                }
            } else if case .unavailable(let reason) = states[engine] {
                Text(reason).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(selected ? Color.accent.opacity(0.1) : Color.tile, in: RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(selected ? Color.periwinkle.opacity(0.6) : Color.line))
    }

    @ViewBuilder private func action(_ engine: SpeechEngine, selected: Bool) -> some View {
        if downloading == engine {
            Button(operation?.isCancelled == true ? "Cancelling…" : "Cancel") { operation?.cancel() }
                .keyboardShortcut(.cancelAction)
        } else {
            switch states[engine] {
            case nil: ProgressView().controlSize(.small)
            case .installed where selected:
                Text("Selected").foregroundStyle(Color.minty).fontWeight(.medium)
            case .installed:
                Button("Use") { studio.selectEngine(engine) }
                    .accessibilityLabel("Use " + engine.rawValue)
                    .disabled(downloading != nil)
            case .needsDownload:
                Button { install(engine) } label: {
                    Label(downloadLabel(engine), systemImage: "arrow.down.circle")
                        .font(.system(size: 12, weight: .medium))
                }.disabled(downloading != nil)
                    .accessibilityLabel("Download " + engine.rawValue)
            case .unavailable:
                Text("Unavailable").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func detail(_ engine: SpeechEngine) -> String {
        switch engine {
        case .apple: return "Default · Managed by macOS"
        case .parakeet: return "English only · NVIDIA 0.6B"
        case .whisper:
            return studio.locale.language.languageCode?.identifier == "en"
                ? "English · OpenAI Whisper Base" : "Multilingual · OpenAI Whisper Base"
        }
    }

    private func downloadLabel(_ engine: SpeechEngine) -> String {
        switch engine {
        case .apple: return "Download language"
        case .parakeet: return "Download · 614 MB"
        case .whisper: return WhisperTranscript.downloadLabel(locale: studio.locale)
        }
    }

    private func refresh(_ engine: SpeechEngine) async {
        do { states[engine] = try await studio.recognizer.status(of: engine, locale: studio.locale) }
        catch { if !Task.isCancelled { states[engine] = .unavailable(error.localizedDescription) } }
    }

    private func install(_ engine: SpeechEngine) {
        guard downloading == nil, states[engine] == .needsDownload else { return }
        let id = UUID(), locale = studio.locale
        downloadID = id
        problem = nil
        downloading = engine
        fraction = 0
        studio.installingModel = true
        let progress: @Sendable (Double) -> Void = { value in
            Task { @MainActor in
                guard downloadID == id else { return }
                fraction = min(1, max(fraction, value))
            }
        }
        operation = Task {
            defer {
                downloadID = nil
                downloading = nil
                operation = nil
                studio.installingModel = false
            }
            do {
                switch engine {
                case .apple: try await AppleTranscript.install(locale: locale)
                case .parakeet: try await ParakeetTranscript.install(progress: progress)
                case .whisper: try await WhisperTranscript.install(locale: locale, progress: progress)
                }
                try Task.checkCancellation()
                await refresh(engine)
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }
}
