import SwiftUI
import AVFoundation

struct Setup: View {
    @ObservedObject var studio: Studio
    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 645
            HStack(alignment: .top, spacing: 34) {
                VStack(alignment: .leading, spacing: compact ? 14 : 20) {
                    Text(studio.project.clips.isEmpty ? "New recording" : "Record another take")
                        .font(.system(size: 27, weight: .semibold))
                    SourceSwitcher(studio: studio)
                    SourcePreview(studio: studio)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    HStack(spacing: 25) {
                        Toggle("Show cursor", isOn: $studio.cursor)
                        Toggle("Highlight clicks", isOn: $studio.clicks).disabled(!studio.cursor)
                        Spacer()
                        if studio.directory == nil && !studio.recent.isEmpty {
                            Menu("Recent projects") {
                                ForEach(studio.recent, id: \.self) { path in
                                    Button(URL(fileURLWithPath: path).lastPathComponent) { studio.open(URL(fileURLWithPath: path)) }
                                }
                            }.fixedSize()
                        }
                    }.toggleStyle(.checkbox).disabled(studio.isPicking || studio.countdown != nil)
                }
                .padding(.vertical, 6)
                VStack(spacing: compact ? 14 : 20) {
                    VStack(spacing: 0) {
                        deviceRow("Microphone", "mic.fill", $studio.microphone, $studio.micID, studio.devices)
                        Divider()
                        option("System audio", "speaker.wave.2.fill", "Sound from your Mac", $studio.system)
                        Divider()
                        deviceRow("Camera", "video.fill", $studio.camera, $studio.cameraID, studio.cameras)
                        Divider()
                        option("Transcribe after recording", "captions.bubble.fill",
                               studio.microphone || studio.system ? "On this Mac" : "Enable an audio input",
                               $studio.automaticallyTranscribe)
                            .disabled(!studio.microphone && !studio.system)
                        if studio.automaticallyTranscribe && (studio.microphone || studio.system) {
                            if studio.microphone && studio.system {
                                Picker("Transcribe", selection: $studio.useSystemTranscript) {
                                    Text("Microphone").tag(false)
                                    Text("System audio").tag(true)
                                }.font(.caption).padding(.bottom, 6)
                            }
                            SpeechSettings(studio: studio).padding(.bottom, 16)
                        }
                    }.disabled(studio.isPicking || studio.countdown != nil).padding(.horizontal, 17)
                    .background(Color.panel, in: RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.line))
                    Spacer(minLength: 0)
                    VStack(spacing: 11) {
                        let choose = studio.windowMode ? "Choose a window" : "Choose a screen"
                        if studio.isPicking {
                            Button("Cancel selection") { studio.clearSource() }
                                .buttonStyle(PillStyle(large: true))
                        } else if let countdown = studio.countdown {
                            CountdownActions(studio: studio, countdown: countdown)
                        } else {
                            Button { studio.pickSource() } label: {
                                Label(choose, systemImage: "rectangle.dashed.badge.record")
                            }.buttonStyle(PillStyle(fill: Color.accent, large: true))
                        }
                        Label("Saved locally in " + (studio.directory?.lastPathComponent ?? "Movies/RecRec"), systemImage: "folder")
                            .foregroundStyle(.secondary).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                    }
                }.frame(width: 325)
            }.padding(.horizontal, compact ? 28 : 42).padding(.vertical, compact ? 24 : 40)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .onAppear { studio.refreshDevices() }
    }

    func deviceRow(_ title: String, _ icon: String, _ enabled: Binding<Bool>, _ selected: Binding<String>, _ devices: [AVCaptureDevice]) -> some View {
        HStack(spacing: 13) {
            inputIcon(icon, enabled.wrappedValue)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: 14, weight: .semibold))
                DeviceMenu(selected: selected, devices: devices)
            }
            Spacer()
            Toggle(title, isOn: enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }.frame(height: 70)
    }

    func option(_ title: String, _ icon: String, _ detail: String, _ enabled: Binding<Bool>) -> some View {
        HStack(spacing: 13) {
            inputIcon(icon, enabled.wrappedValue)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Toggle(title, isOn: enabled).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }.frame(height: 70)
    }

    func inputIcon(_ icon: String, _ enabled: Bool) -> some View {
        Image(systemName: icon).font(.system(size: 16)).foregroundStyle(enabled ? Color.periwinkle : Color.secondary)
            .frame(width: 36, height: 36)
            .background(enabled ? Color.accent.opacity(0.18) : Color.tile, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct DeviceMenu: View {
    @Binding var selected: String
    let devices: [AVCaptureDevice]
    var body: some View {
        Menu {
            Button("System default") { selected = "" }
            ForEach(devices, id: \.uniqueID) { device in
                Button(device.localizedName) { selected = device.uniqueID }
            }
        } label: {
            Text(devices.first { $0.uniqueID == selected }?.localizedName ?? "System default")
                .lineLimit(1).truncationMode(.tail)
        }.menuStyle(.borderlessButton).font(.system(size: 12)).foregroundStyle(.secondary)
    }
}

private struct CountdownActions: View {
    @ObservedObject var studio: Studio
    @ObservedObject var countdown: RecordingCountdown
    var body: some View {
        Button { studio.stopTake() } label: {
            Label("Stop countdown (\(countdown.remaining)s)", systemImage: "stop.fill")
        }.buttonStyle(PillStyle(fill: .coral, large: true))
    }
}

struct SpeechSettings: View {
    @ObservedObject var studio: Studio

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Picker("Language", selection: $studio.localeID) {
                ForEach(languages, id: \.self) { id in
                    Text(Locale.current.localizedString(forIdentifier: id) ?? id).tag(id)
                }
            }
            HStack {
                Label(studio.speechEngine.rawValue, systemImage: "waveform").fontWeight(.medium)
                Spacer()
                Button("Models…") { studio.openModels() }.controlSize(.small)
            }
            switch studio.modelState {
            case nil: Text("Checking model…").foregroundStyle(.secondary)
            case .installed: Label("Ready on this Mac", systemImage: "checkmark.circle").foregroundStyle(Color.minty)
            case .needsDownload: Text("Open Models to download for this language.").foregroundStyle(.orange)
            case .unavailable: Text("Choose another language or model.").foregroundStyle(.orange)
            }
        }.font(.caption)
        .task(id: studio.localeID + studio.speechEngine.rawValue) { await studio.checkSelectedModel() }
    }

    var languages: [String] {
        let ids = ["en_US", "en_GB", "en_AU", "en_NZ", "fr_FR", "de_DE", "es_ES", "es_MX", "it_IT", "pt_BR", "ja_JP", "zh_CN", "ko_KR", "nl_NL", "hi_IN"]
        return ids.contains(Locale.current.identifier) ? ids : [Locale.current.identifier] + ids
    }
}

private struct SourceSwitcher: View {
    @ObservedObject var studio: Studio
    var body: some View {
        HStack(spacing: 9) {
            HStack(spacing: 4) {
                sourceButton(false, "Screen", "display")
                sourceButton(true, "Window", "macwindow")
            }.padding(4).background(Color.tile, in: RoundedRectangle(cornerRadius: 12))
            Spacer(minLength: 4)
            if studio.currentSource != nil {
                Button { studio.pickSource() } label: {
                    Label("Change source", systemImage: "arrow.triangle.2.circlepath")
                }.buttonStyle(PillStyle())
            }
            Button { studio.refreshDevices() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.plain).help("Refresh cameras and microphones")
        }.disabled(studio.isPicking || studio.countdown != nil)
    }

    func sourceButton(_ isWindow: Bool, _ name: String, _ icon: String) -> some View {
        let selected = studio.windowMode == isWindow
        return Button {
            studio.windowMode = isWindow
            studio.pickSource()
        } label: {
            Label(name, systemImage: icon).fontWeight(.medium).fixedSize()
                .padding(.horizontal, 14).frame(height: 32)
                .background(selected ? Color.white.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 9))
                .foregroundStyle(selected ? .white : .secondary)
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private struct SourcePreview: View {
    @ObservedObject var studio: Studio
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 20).fill(Color.panel)
            LinearGradient(colors: [Color(red: 0.14, green: 0.14, blue: 0.22), Color.panel], startPoint: .top, endPoint: .bottom)
            Canvas { context, size in
                for x in stride(from: 12.0, through: size.width, by: 20) {
                    for y in stride(from: 12.0, through: size.height, by: 20) {
                        context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.5, height: 1.5)), with: .color(.white.opacity(0.11)))
                    }
                }
            }
            VStack(spacing: 16) {
                if studio.isPicking {
                    ProgressView()
                    Text(studio.windowMode ? "Select a window in the macOS picker" : "Select a screen in the macOS picker")
                } else if let problem = studio.sourceProblem {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                    Text(problem).multilineTextAlignment(.center).frame(maxWidth: 380)
                } else if let source = studio.currentSource {
                    Image(systemName: source.isWindow ? "macwindow" : "display")
                        .font(.system(size: 58, weight: .light)).foregroundStyle(Color.periwinkle)
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "checkmark.circle.fill").symbolRenderingMode(.palette)
                                .foregroundStyle(Color.panel, Color.minty).font(.title).offset(x: 9, y: 6)
                        }
                    Text(source.title).font(.title2.bold()).lineLimit(3).multilineTextAlignment(.center)
                    Text("Recording starts when the countdown ends.")
                        .foregroundStyle(.secondary)
                } else {
                    MiniDisplay()
                    Text(studio.windowMode ? "Select a window to record" : "Choose what to record")
                        .font(.system(size: 20, weight: .semibold))
                    Text(studio.camera
                         ? "Drag your camera into place during the 10-second countdown. Press Stop to cancel."
                         : "Selecting a source starts a 10-second countdown. Press Stop to cancel.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }.padding(18)
        }.clipShape(RoundedRectangle(cornerRadius: 20))
            .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.line))
    }
}

private struct MiniDisplay: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14).fill(Color.accent.opacity(0.18))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.17)))
                .rotationEffect(.degrees(-10)).offset(x: -10, y: -5)
            VStack(spacing: 0) {
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { _ in Circle().fill(.white.opacity(0.55)).frame(width: 5) }
                    Spacer()
                }.padding(.leading, 10).frame(height: 19).background(.black.opacity(0.12))
                ZStack {
                    LinearGradient(colors: [Color.accent, Color(red: 0.52, green: 0.31, blue: 0.87), Color(red: 0.99, green: 0.50, blue: 0.59)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Circle().fill(.white.opacity(0.22)).frame(width: 56)
                    Circle().fill(Color.coral).frame(width: 38).overlay(Circle().stroke(.white, lineWidth: 3))
                    Image(systemName: "cursorarrow").font(.system(size: 27, weight: .bold)).shadow(radius: 3).offset(x: 21, y: 20)
                }
            }.background(Color(red: 0.32, green: 0.32, blue: 0.5))
            .clipShape(RoundedRectangle(cornerRadius: 13)).overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.white.opacity(0.48)))
            .rotationEffect(.degrees(4))
        }.frame(width: 158, height: 106).shadow(color: Color.accent.opacity(0.22), radius: 18, y: 5).padding(.bottom, 10)
    }
}
