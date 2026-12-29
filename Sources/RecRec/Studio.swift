import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import RecCore

enum Inspector: String, CaseIterable { case video = "Video", audio = "Audio", captions = "Captions" }
enum Mode { case setup, edit, recording, dubbing }

@MainActor final class Studio: ObservableObject {
    @Published var mode: Mode = .setup
    @Published var busy: String?
    @Published var message: String?
    @Published var project = Project(title: "")
    @Published var directory: URL?
    @Published var selected: UUID?
    @Published var inspector = Inspector.video
    @Published var showCaptions = true
    @Published var exportShown = false
    @Published var driveSheet: DriveAction?
    @Published var exportProgress: Double?
    var sample: URL? {
        if let bundled = Bundle.main.url(forResource: "Sample", withExtension: nil),
           FileManager.default.isReadableFile(atPath: bundled.appendingPathComponent(Project.fileName).path) {
            return bundled
        }
        let url = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Sample", isDirectory: true)
        return FileManager.default.isReadableFile(atPath: url.appendingPathComponent(Project.fileName).path) ? url : nil
    }
    @Published var recent = UserDefaults.standard.stringArray(forKey: "recentProjects") ?? []
    @Published var currentSource: CaptureSource?
    var sourcePicker: SourcePicker?
    @Published var windowMode = false
    @Published var devices = [AVCaptureDevice]()
    @Published var cameras = [AVCaptureDevice]()
    @Published var isPicking = false
    @Published var sourceProblem: String?
    @Published var microphone = true
    @Published var system = true
    @Published var camera = true
    @Published var cursor = true
    @Published var clicks = true
    @Published var automaticallyTranscribe = true
    @Published var speechEngine: SpeechEngine = .apple
    @Published var modelState: ModelState?
    @Published var modelsShown = false
    @Published var installingModel = false
    @Published var lastRecognizer: SpeechEngine?
    @Published var useSystemTranscript = false
    @Published var countdown: RecordingCountdown?
    var previewTask: Task<Void, Never>?
    @Published var transcriptionTask: Task<Void, Never>?
    @Published var localeID = Locale.current.identifier
    @Published var micID = ""
    @Published var cameraID = ""
    @Published var voiceStart = 0.0
    @Published var replacing: UUID?
    @Published var started = Date()
    @Published var stopReason: String?
    @Published var canUndo = false
    @Published var canRedo = false
    @Published var conflict: URL?
    var lastSaved: Data?
    var history = [Project](), future = [Project]()
    var lastChange = Date.distantPast
    var pendingSave: Task<Void, Never>?
    private(set) var needsSave = false
    weak var mainWindow: NSWindow?
    let player = ClipPlayer()
    let capture: any RecordingCapture
    let voice = VoiceRecorder()
    let floating = FloatingControls()
    var renderer: Renderer?
    var takePath = ""
    var index: Int? { project.clips.firstIndex { $0.id == selected } }
    var clip: Clip? { index.map { project.clips[$0] } }
    var locked: Bool { driveSheet != nil || modelsShown || installingModel || isPicking || countdown != nil || busy != nil || mode == .recording || mode == .dubbing || exportProgress != nil }
    var locale: Locale { Locale(identifier: localeID) }

    let recognizer: FileTranscriber

    init(recognizer: FileTranscriber? = nil, capture: (any RecordingCapture)? = nil) {
        self.capture = capture ?? CaptureEngine()
        self.recognizer = recognizer ?? FileTranscriber()
        if let choice = UserDefaults.standard.string(forKey: "speechEngine"),
           let saved = SpeechEngine(rawValue: choice) {
            speechEngine = saved
        }
        player.onEnd = { [weak self] in self?.playNext() }
        voice.onError = { [weak self] reason in self?.stopReason = reason; self?.stopVoice() }
        self.capture.onError = { [weak self] reason in self?.stopReason = reason; self?.stopTake() }
    }

    func playNext() {
        if mode == .dubbing { stopVoice(); return }
        guard mode == .edit, let index, index + 1 < project.clips.count else { return }
        select(project.clips[index + 1].id)
        player.play()
    }

    func select(_ id: UUID?) {
        player.pause()
        lastRecognizer = nil
        selected = id
        replacing = nil
        if let directory, let clip { player.load(clip, in: directory) }
        else { player.unload() }
    }

    func togglePlay() {
        guard !locked, mode == .edit, let clip else { return }
        if player.playing { player.pause(); return }
        if player.time >= clip.trimEnd - 0.02 {
            if selected == project.clips.last?.id { select(project.clips.first?.id) }
            if let start = self.clip?.trimStart { player.seek(start) }
        }
        player.play()
    }

    func edit(_ action: (inout Clip) -> Void) {
        guard let index else { return }
        var next = project
        action(&next.clips[index])
        guard next != project else { return }
        let old = project.clips[index], new = next.clips[index]
        change(next, coalesce: true)
        if old.audio != new.audio || old.trimStart != new.trimStart || old.trimEnd != new.trimEnd ||
            old.camera?.file != new.camera?.file || old.video != new.video {
            if let directory { player.load(new, in: directory) }
        }
    }

    func change(_ next: Project, coalesce: Bool = false) {
        if !coalesce || Date().timeIntervalSince(lastChange) > 0.45 {
            history.append(project)
            if history.count > 80 { history.removeFirst() }
        }
        lastChange = coalesce ? Date() : .distantPast
        future.removeAll()
        project = next
        scheduleSave()
    }

    func undo(_ backwards: Bool) {
        guard !locked else { return }
        if backwards, let previous = history.popLast() { future.append(project); project = previous }
        else if !backwards, let next = future.popLast() { history.append(project); project = next }
        else { return }
        lastChange = .distantPast
        select(index != nil ? selected : project.clips.first?.id)
        scheduleSave()
    }

    func scheduleSave() {
        needsSave = true
        canUndo = !history.isEmpty; canRedo = !future.isEmpty
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(240))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    @discardableResult func save() -> Bool {
        pendingSave?.cancel()
        pendingSave = nil
        guard let directory else { return true }
        let file = directory.appendingPathComponent(Project.fileName)
        do {
            if let lastSaved, (try? Data(contentsOf: file)) != lastSaved {
                let draft = conflict ?? directory.appendingPathComponent("unsaved-\(UUID().uuidString).json")
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                try encoder.encode(project).write(to: draft, options: .atomic)
                if conflict == nil {
                    conflict = draft
                    message = "project.json changed on disk. RecRec kept your edits in \(draft.lastPathComponent). Reload from the Project menu to use the external changes."
                }
                needsSave = false
                return true
            }
            try project.save(in: directory)
            lastSaved = try Data(contentsOf: file)
            conflict = nil
            needsSave = false
            return true
        } catch { message = "Could not save this project. \(error.localizedDescription)"; return false }
    }

    func remember(_ url: URL) {
        recent = Array(([url.path] + recent.filter { $0 != url.path }).prefix(8))
        UserDefaults.standard.set(recent, forKey: "recentProjects")
    }

    private func includeGuide(in directory: URL) {
        guard let guide = Bundle.main.url(forResource: "EDITING", withExtension: "md") else { return }
        try? FileManager.default.copyItem(at: guide, to: directory.appendingPathComponent("EDITING.md"))
    }

    func trySample(_ source: URL) {
        do {
            let files = FileManager.default
            let movies = try files.url(for: .moviesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let root = movies.appendingPathComponent("RecRec", isDirectory: true)
            let target = root.appendingPathComponent("Night Drive Sample", isDirectory: true)
            if !files.fileExists(atPath: target.path) {
                try files.createDirectory(at: root, withIntermediateDirectories: true)
                try files.copyItem(at: source, to: target)
                includeGuide(in: target)
            }
            open(target)
        } catch { message = error.localizedDescription }
    }

    func reset() {
        guard !locked, !needsSave || save() else { return }
        select(nil)
        project = Project(title: ""); directory = nil; lastSaved = nil; conflict = nil
        canUndo = false; canRedo = false; history = []; future = []
        mode = .setup; clearSource()
    }

    func ensureDirectory() throws -> URL {
        if let directory { return directory }
        let movies = try FileManager.default.url(for: .moviesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        var title = "Recording " + stamp.string(from: Date())
        let root = movies.appendingPathComponent("RecRec", isDirectory: true)
        if FileManager.default.fileExists(atPath: root.appendingPathComponent(title).path) {
            title += " " + UUID().uuidString.prefix(5)
        }
        let url = root.appendingPathComponent(title, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let new = Project(title: title)
        try new.save(in: url)
        includeGuide(in: url)
        project = new; directory = url
        lastSaved = try Data(contentsOf: url.appendingPathComponent(Project.fileName))
        remember(url)
        return url
    }

    func open(_ path: URL? = nil) {
        guard !locked else { return }
        player.pause()
        var target = path
        if target == nil {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true; panel.allowedContentTypes = [.json]
            panel.message = "Choose a project folder or its project.json"
            if panel.runModal() == .OK { target = panel.url }
        }
        guard var url = target else { return }
        if url.lastPathComponent == Project.fileName { url.deleteLastPathComponent() }
        if needsSave && !save() { return }
        do {
            let opened = try Project.read(from: url)
            let data = try Data(contentsOf: url.appendingPathComponent(Project.fileName))
            let previous = directory == url ? selected : nil
            clearSource()
            player.unload()
            project = opened; directory = url; lastSaved = data; conflict = nil
            history = []; future = []; canUndo = false; canRedo = false
            remember(url)
            select(opened.clips.first(where: { $0.id == previous })?.id ?? opened.clips.first?.id)
            mode = .edit
        } catch { message = error.localizedDescription }
    }

    func reveal() {
        guard let directory else { return }
        NSWorkspace.shared.activateFileViewerSelecting([directory.appendingPathComponent(Project.fileName)])
    }

    func add(_ new: [Clip]) {
        guard let first = new.first else { return }
        clearSource()
        var next = project
        next.clips += new
        change(next); select(first.id); mode = .edit
        save()
    }

    func pickFiles(audio: Bool = false) {
        guard !locked else { return }
        player.pause()
        let panel = NSOpenPanel()
        panel.allowedContentTypes = audio ? [.audio] : [.movie, .mpeg4Movie, .quickTimeMovie]
        panel.allowsMultipleSelection = !audio
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let first = panel.urls.first else { return }
        busy = "Importing media…"
        Task {
            defer { busy = nil }
            var added = [Clip]()
            do {
                let directory = try ensureDirectory()
                if audio {
                    let track = try await Media.copyAudio(first, into: directory, at: max(clip?.trimStart ?? 0, player.time))
                    edit { $0.audio.append(track) }
                } else {
                    for url in panel.urls { added.append(try await Media.copyMovie(url, into: directory)) }
                }
            } catch { message = error.localizedDescription }
            add(added)
        }
    }

    func arrange(_ delta: Int) {
        guard let index, project.clips.indices.contains(index + delta) else { return }
        var next = project
        next.clips.swapAt(index, index + delta)
        change(next)
    }

    func remove() {
        guard let index else { return }
        var next = project
        next.clips.remove(at: index)
        change(next)
        select(next.clips.isEmpty ? nil : next.clips[min(index, next.clips.count - 1)].id)
    }

    func split() {
        guard let index, let clip else { return }
        do {
            let pieces = try clip.split(at: player.time)
            var next = project
            next.clips.replaceSubrange(index...index, with: pieces)
            change(next)
            select(pieces[1].id)
        } catch { message = error.localizedDescription }
    }

    func showSetup() {
        guard !locked else { return }
        player.pause()
        mode = .setup
    }
}
