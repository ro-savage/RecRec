import SwiftUI
import UniformTypeIdentifiers
import RecCore

struct ExportSheet: View {
    @ObservedObject var studio: Studio
    @State private var format = "mp4"
    @State private var quality = "balanced"
    @State private var height = 1080
    @State private var captions = true
    @State private var failed: String?
    @State private var finished: URL?
    @State private var cancelling = false
    @State private var job: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack {
                Text("Export video").font(.title2.bold())
                Spacer()
                Text(clockText(studio.project.duration, fraction: true)).monospacedDigit().foregroundStyle(.secondary)
            }
            if let finished {
                Label("Saved \(finished.lastPathComponent)", systemImage: "checkmark.circle.fill")
                    .font(.headline).foregroundStyle(Color.minty).lineLimit(2)
                HStack {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([finished]) }
                    Spacer()
                    Button("Done") { studio.exportShown = false }.keyboardShortcut(.defaultAction)
                }
            } else if let value = studio.exportProgress {
                ProgressView(value: value)
                HStack {
                    Text(cancelling ? "Cancelling…" : "Rendering \(Int(value * 100))%").monospacedDigit()
                    Spacer()
                    Button("Cancel") { cancelling = true; job?.cancel(); studio.renderer?.cancel() }.disabled(cancelling)
                }
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    Picker("Format", selection: $format) {
                        Text("MP4  ·  H.264").tag("mp4")
                        Text("MOV  ·  HEVC").tag("mov")
                        Text("WebM  ·  VP9").tag("webm")
                    }.pickerStyle(.segmented).labelsHidden()
                    Picker("Resolution", selection: $height) {
                        ForEach([720, 1080, 1440, 2160], id: \.self) { h in Text("\(h * 16 / 9) × \(h)  ·  30 fps").tag(h) }
                    }
                    Picker("Quality", selection: $quality) {
                        Text("Compact").tag("compact")
                        Text("Balanced").tag("balanced")
                        Text("High").tag("high")
                    }.pickerStyle(.segmented)
                    Toggle("Burn captions into the video", isOn: $captions)
                        .disabled(studio.project.timelineCaptions.isEmpty)
                    Text("All takes will play in order. Compressed files use AAC audio, or Opus for WebM.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let failed { Text(failed).foregroundStyle(Color.coral).lineLimit(6).textSelection(.enabled) }
                HStack {
                    Button("Cancel") { studio.exportShown = false }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Choose destination…") { begin() }.keyboardShortcut(.defaultAction)
                }
            }
        }.padding(25).frame(width: 445).background(Color.panel)
            .interactiveDismissDisabled(studio.exportProgress != nil)
            .onAppear { captions = studio.showCaptions && !studio.project.timelineCaptions.isEmpty }
    }

    private func begin() {
        guard let dir = studio.directory else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: format) ?? .movie]
        panel.nameFieldStringValue = studio.project.title.replacingOccurrences(of: "/", with: "-") + "." + format
        panel.prompt = "Export"
        guard panel.runModal() == .OK, let output = panel.url else { return }
        let renderer = Renderer()
        studio.renderer = renderer
        studio.exportProgress = 0
        failed = nil; cancelling = false
        let options = RenderOptions(height: height, quality: quality, burnCaptions: captions)
        job = Task {
            defer { studio.renderer = nil; studio.exportProgress = nil; job = nil }
            do {
                try await renderer.render(studio.project, in: dir, to: output, options: options) { value in
                    Task { @MainActor in
                        if studio.renderer === renderer { studio.exportProgress = value }
                    }
                }
                finished = output
            } catch is CancellationError { }
            catch { failed = error.localizedDescription }
        }
    }
}

extension Studio {
    func saveText(srt: Bool) {
        let panel = NSSavePanel()
        let ext = srt ? "srt" : "txt"
        panel.allowedContentTypes = [UTType(filenameExtension: ext) ?? .plainText]
        panel.nameFieldStringValue = project.title.replacingOccurrences(of: "/", with: "-") + "." + ext
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try (srt ? project.srt : project.transcript).write(to: url, atomically: true, encoding: .utf8) }
        catch { message = error.localizedDescription }
    }
}
