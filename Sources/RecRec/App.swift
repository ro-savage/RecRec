import SwiftUI
import RecCore

@main struct RecRecApp: App {
    @NSApplicationDelegateAdaptor(RecDelegate.self) var delegate
    @StateObject private var studio = Studio()

    var body: some Scene {
        Window("RecRec", id: "studio") {
            Workspace(studio: studio)
                .preferredColorScheme(.dark)
                .frame(minWidth: 1000, minHeight: 650)
                .background(WindowReader { window in
                    studio.mainWindow = window
                    delegate.studio = studio
                    window.backgroundColor = NSColor(Color.base)
                })
                .onAppear {
                    if let i = CommandLine.arguments.firstIndex(of: "--project"), i + 1 < CommandLine.arguments.count {
                        studio.open(URL(fileURLWithPath: CommandLine.arguments[i + 1]))
                    }
                }
        }
        .defaultSize(width: 1180, height: 755)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New project") { studio.reset() }.keyboardShortcut("n")
                    .disabled(studio.locked)
                Button("Open project…") { studio.open() }.keyboardShortcut("o")
                    .disabled(studio.locked)
                Button("Import movie…") { studio.pickFiles() }.keyboardShortcut("i")
                    .disabled(studio.locked)
            }
            CommandMenu("Project") {
                Button("Transcription models…") { studio.openModels() }.disabled(studio.locked)
                Button("Google Drive…") { studio.openDrive(.settings) }.disabled(studio.locked || studio.exportShown)
                Button("New recording") { studio.showSetup() }.keyboardShortcut("r")
                    .disabled(studio.locked)
                Button(studio.countdown == nil ? "Stop recording" : "Cancel countdown") {
                    if studio.mode == .dubbing { studio.stopVoice() } else { studio.stopTake() }
                }.keyboardShortcut(".", modifiers: [.command, .shift])
                    .disabled(studio.countdown == nil && studio.mode != .recording && studio.mode != .dubbing)
                Divider()
                Button("Show files in Finder") { studio.reveal() }.keyboardShortcut("f", modifiers: [.command, .shift])
                    .disabled(studio.directory == nil || studio.locked)
                Button("Reload from disk") { studio.open(studio.directory) }.keyboardShortcut("r", modifiers: [.command, .shift])
                    .disabled(studio.directory == nil || studio.locked)
                Divider()
                Button("Undo project change") { studio.undo(true) }.keyboardShortcut("z", modifiers: [.command, .option])
                    .disabled(!studio.canUndo || studio.locked)
                Button("Redo project change") { studio.undo(false) }.keyboardShortcut("z", modifiers: [.command, .option, .shift])
                    .disabled(!studio.canRedo || studio.locked)
                Button("Split take") { studio.split() }.keyboardShortcut("b")
                    .disabled(studio.mode != .edit || studio.locked || studio.clip == nil)
                Button("Export…") { studio.player.pause(); studio.exportShown = true }.keyboardShortcut("e")
                    .disabled(studio.mode != .edit || studio.locked || studio.project.clips.isEmpty)
                Button("Upload to Google Drive") { studio.openDrive(.upload) }
                    .disabled(studio.mode != .edit || studio.locked || studio.exportShown || studio.project.clips.isEmpty)
            }
        }
    }
}

@MainActor final class RecDelegate: NSObject, NSApplicationDelegate {
    weak var studio: Studio?
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // AppKit also asks this when recording hides the last standard window.
        // Requesting termination here would route the hide through stopTake().
        studio?.locked != true
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let studio else { return .terminateNow }
        if studio.mode == .recording || studio.countdown != nil { studio.stopTake(); return .terminateCancel }
        if studio.mode == .dubbing { studio.stopVoice(); return .terminateCancel }
        if studio.locked { NSSound.beep(); return .terminateCancel }
        if studio.needsSave && !studio.save() { studio.restoreWindow(); return .terminateCancel }
        return .terminateNow
    }
}

private struct WindowReader: NSViewRepresentable {
    let didRead: (NSWindow) -> Void
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { if let window = view.window { didRead(window) } }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct Workspace: View {
    @ObservedObject var studio: Studio
    var body: some View {
        ZStack {
            Color.base.ignoresSafeArea()
            VStack(spacing: 0) {
                TopBar(studio: studio)
                Divider()
                if studio.mode == .recording {
                    VStack(spacing: 20) {
                        Text("Recording in progress").font(.title2)
                        Text(studio.started, style: .timer).monospacedDigit().font(.title)
                        Button { studio.stopTake() } label: { Label("Stop recording", systemImage: "stop.fill") }
                            .buttonStyle(PillStyle(fill: Color.coral))
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if studio.mode == .setup {
                    Setup(studio: studio)
                } else {
                    Editor(studio: studio, player: studio.player)
                }
            }
            .disabled(studio.busy != nil)
            if let busy = studio.busy {
                Color.black.opacity(0.46).ignoresSafeArea()
                HStack(spacing: 14) {
                    ProgressView().controlSize(.small)
                    Text(busy).font(.headline)
                    if let task = studio.transcriptionTask {
                        Button("Cancel") { task.cancel() }.keyboardShortcut(.cancelAction)
                    }
                }.padding(24).background(Color.panel, in: RoundedRectangle(cornerRadius: 18)).shadow(radius: 16)
            }
        }
        .tint(Color.accent)
        .onChange(of: studio.locked) { _, locked in
            studio.mainWindow?.standardWindowButton(.closeButton)?.isEnabled = !locked
        }
        .sheet(isPresented: $studio.modelsShown, onDismiss: {
            Task { await studio.checkSelectedModel() }
        }) { SpeechModelsSheet(studio: studio) }
        .sheet(isPresented: $studio.exportShown) { ExportSheet(studio: studio) }
        .sheet(item: $studio.driveSheet) { action in DriveSheet(studio: studio, action: action) }
        .alert("RecRec", isPresented: Binding(get: { studio.message != nil }, set: { if !$0 { studio.message = nil } })) {
            Button("OK") { studio.message = nil }
        } message: { Text(studio.message ?? "") }
    }
}

private struct TopBar: View {
    @ObservedObject var studio: Studio
    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "record.circle.fill").font(.system(size: 23, weight: .bold))
                    .symbolRenderingMode(.palette).foregroundStyle(Color.coral, .white)
                Text("RecRec").font(.system(size: 18, weight: .bold, design: .rounded))
            }
            if studio.directory != nil {
                Divider().frame(height: 18).padding(.horizontal, 5)
                Menu {
                    Button("Show files in Finder") { studio.reveal() }
                    Button("Reload from disk") { studio.open(studio.directory) }
                    Divider()
                    Button("New project") { studio.reset() }
                    Button("Open project…") { studio.open() }
                } label: {
                    Label(studio.project.title, systemImage: "folder").fontWeight(.medium).lineLimit(1)
                }.menuStyle(.borderlessButton).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 290, alignment: .leading)
                if studio.conflict != nil { Text("Saved to a separate file").foregroundStyle(.orange) }
            }
            Spacer()
            if studio.mode == .edit || studio.mode == .dubbing {
                Button { studio.undo(true) } label: { Image(systemName: "arrow.uturn.backward") }
                    .help("Undo project change").disabled(!studio.canUndo)
                Button { studio.undo(false) } label: { Image(systemName: "arrow.uturn.forward") }
                    .help("Redo project change").disabled(!studio.canRedo)
                Divider().frame(height: 18).padding(.horizontal, 4)
                Button { studio.showSetup() } label: { Label("Record", systemImage: "record.circle").foregroundStyle(Color.coral) }
                    .buttonStyle(PillStyle())
                Button { studio.openDrive(.upload) } label: { Label("Upload", systemImage: "icloud.and.arrow.up") }
                    .buttonStyle(PillStyle()).disabled(studio.mode != .edit || studio.project.clips.isEmpty)
                    .help("Upload an MP4 to Google Drive. Anyone with the link can view it.")
                Button { studio.player.pause(); studio.exportShown = true } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .buttonStyle(PillStyle(fill: Color.accent)).disabled(studio.project.clips.isEmpty)
            } else {
                if studio.directory != nil {
                    Button { studio.clearSource(); studio.mode = .edit } label: { Label("Back to editor", systemImage: "chevron.left") }
                        .buttonStyle(PillStyle())
                } else {
                    if let sample = studio.sample {
                        Button { studio.trySample(sample) } label: { Label("Try sample", systemImage: "play.rectangle") }
                            .foregroundStyle(Color.periwinkle).padding(.trailing, 6)
                    }
                    Button { studio.open() } label: { Label("Open project", systemImage: "folder") }.buttonStyle(PillStyle())
                }
                Button { studio.pickFiles() } label: { Label("Import movie", systemImage: "square.and.arrow.down") }
                    .buttonStyle(PillStyle())
            }
        }.padding(.horizontal, 24).frame(height: 60).buttonStyle(.plain)
            .disabled(studio.locked)
    }
}

extension Color {
    static let base = Color(red: 0.069, green: 0.073, blue: 0.091)
    static let panel = Color(red: 0.11, green: 0.115, blue: 0.145)
    static let tile = Color.white.opacity(0.062)
    static let line = Color.white.opacity(0.105)
    static let accent = Color(red: 0.435, green: 0.393, blue: 0.96)
    static let periwinkle = Color(red: 0.70, green: 0.68, blue: 1)
    static let coral = Color(red: 1.0, green: 0.35, blue: 0.38)
    static let minty = Color(red: 0.36, green: 0.87, blue: 0.75)
}

struct PillStyle: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    var fill: Color = .tile
    var large = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: large ? 15 : 13, weight: .semibold))
            .padding(.horizontal, large ? 18 : 13)
            .frame(maxWidth: large ? .infinity : nil, minHeight: large ? 46 : 33)
            .background(fill, in: RoundedRectangle(cornerRadius: large ? 13 : 9))
            .overlay(RoundedRectangle(cornerRadius: large ? 13 : 9).strokeBorder(Color.line))
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.66 : 1) : 0.42)
    }
}

func clockText(_ value: Double, fraction: Bool = false) -> String {
    let tenths = Int(max(0, value.isFinite ? value * 10 : 0).rounded())
    let string = String(format: "%02d:%02d", tenths / 600, (tenths / 10) % 60)
    return fraction ? string + ".\(tenths % 10)" : string
}
