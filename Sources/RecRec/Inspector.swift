import SwiftUI
import RecCore

struct InspectorPane: View {
    @ObservedObject var studio: Studio
    var body: some View {
        VStack(spacing: 0) {
            Picker("Adjust", selection: $studio.inspector) {
                ForEach(Inspector.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).padding(16)
            Divider()
            if let clip = studio.clip {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        switch studio.inspector {
                        case .video: VideoEdits(studio: studio, clip: clip)
                        case .audio: AudioEdits(studio: studio, clip: clip)
                        case .captions: CaptionEdits(studio: studio, clip: clip)
                        }
                    }.padding(17)
                }.id("\(clip.id)-\(studio.inspector.rawValue)")
            } else {
                Spacer()
                Text("Select a take to edit.").foregroundStyle(.secondary)
                Spacer()
            }
        }.frame(maxHeight: .infinity)
    }
}

private struct VideoEdits: View {
    @ObservedObject var studio: Studio
    let clip: Clip
    var body: some View {
        Group {
            Text("Take name").font(.headline)
            TextField("Name", text: Binding(get: { clip.name }, set: { value in studio.edit { $0.name = value } }))
            HStack {
                Text("Trim").font(.headline)
                Spacer()
                Button("Reset") { studio.edit { $0.trimStart = 0; $0.trimEnd = $0.duration } }
                    .buttonStyle(.plain).foregroundStyle(Color.periwinkle)
            }
            TimeFields(start: clip.trimStart, end: clip.trimEnd, duration: clip.duration) { a, b in
                studio.edit { $0.trimStart = a; $0.trimEnd = b }
            }
            HStack {
                Button("Set in here") {
                    let t = studio.player.time
                    if clip.trimEnd - t > 0.05 { studio.edit { $0.trimStart = t } }
                }
                Button("Set out here") {
                    let t = studio.player.time
                    if t - clip.trimStart > 0.05 { studio.edit { $0.trimEnd = t } }
                }
            }
            if let camera = clip.camera {
                Divider()
                Toggle("Camera overlay", isOn: Binding(get: { camera.visible }, set: { value in studio.edit { $0.camera?.visible = value } }))
                    .font(.headline).toggleStyle(.switch).controlSize(.small)
                if camera.visible {
                    Level(title: "Size", value: Binding(get: { camera.size }, set: { new in
                        studio.edit { $0.camera?.resize(to: new) }
                    }), range: 0.08...0.8)
                    Text("Drag the camera in the preview to move it.").font(.caption).foregroundStyle(.secondary)
                    HStack {
                        Button("Add position here") {
                            let time = studio.player.time
                            let point = camera.position(at: time)
                            var moves = camera.moves ?? []
                            guard time > 0, time < clip.trimEnd, !moves.contains(where: { abs($0.time - time) < 0.001 }) else { return }
                            moves.append(CameraMove(time: time, x: point.x, y: point.y))
                            studio.edit { $0.camera?.moves = moves.sorted { $0.time < $1.time } }
                        }.help("Start a new camera position at the playhead, then drag the camera.")
                    }
                    ForEach(camera.moves ?? [], id: \.time) { move in
                        HStack {
                            Button { studio.player.seek(move.time) } label: {
                                Label("Move at " + clockText(move.time, fraction: true), systemImage: "video")
                            }.buttonStyle(.plain).foregroundStyle(Color.periwinkle)
                            Spacer()
                            Button { studio.edit { $0.camera?.moves?.removeAll { $0.time == move.time } } }
                                label: { Image(systemName: "trash") }.buttonStyle(.plain)
                        }
                    }
                }
            }
            Divider()
            HStack {
                Text("Zooms").font(.headline)
                Spacer()
                Button { addZoom() } label: { Label("Add here", systemImage: "plus") }
            }
            if clip.zooms.isEmpty {
                Text("Move the playhead to the start of a detail you want to magnify, then add a zoom.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(clip.zooms) { item in
                ZoomEdit(studio: studio, item: item, duration: clip.duration)
            }
        }
    }

    func addZoom() {
        let start = min(max(clip.trimStart, clip.trimEnd - 0.2), studio.player.time)
        studio.edit { $0.zooms.append(Zoom(start: start, end: min(start + 3, clip.trimEnd))) }
        studio.player.seek(start)
    }
}

private struct ZoomEdit: View {
    @ObservedObject var studio: Studio
    let item: Zoom
    let duration: Double
    func modify(_ change: (inout Zoom) -> Void) {
        studio.edit { clip in
            if let i = clip.zooms.firstIndex(where: { $0.id == item.id }) { change(&clip.zooms[i]) }
        }
    }
    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Button { studio.player.seek(item.start) } label: {
                    Label("Go to " + clockText(item.start, fraction: true), systemImage: "plus.magnifyingglass")
                }.buttonStyle(.plain).foregroundStyle(Color.periwinkle)
                Spacer()
                Button { studio.edit { $0.zooms.removeAll { $0.id == item.id } } } label: { Image(systemName: "trash") }
                    .buttonStyle(.plain).help("Remove zoom")
            }
            TimeFields(start: item.start, end: item.end, duration: duration) { a,b in modify { $0.start = a; $0.end = b } }
            Level(title: "Scale", value: Binding(get: { item.scale }, set: { value in modify { $0.scale = value } }), range: 1...6, scale: true)
            GeometryReader { proxy in
                let w = proxy.size.width, h = proxy.size.height
                let width = w / item.scale, height = h / item.scale
                let x = min(w - width / 2, max(width / 2, w * item.x))
                let y = min(h - height / 2, max(height / 2, h * item.y))
                ZStack {
                    RoundedRectangle(cornerRadius: 7).fill(Color.base)
                    RoundedRectangle(cornerRadius: 4).fill(Color.accent.opacity(0.32))
                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.periwinkle)).frame(width: width, height: height)
                        .position(x: x, y: y)
                    Image(systemName: "scope").position(x: x, y: y)
                }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { event in
                    modify { $0.x = max(0, min(1, event.location.x / w)); $0.y = max(0, min(1, event.location.y / h)) }
                })
            }.aspectRatio(16 / 9, contentMode: .fit).frame(maxWidth: 200)
            Text("Drag to position the zoom.").font(.caption).foregroundStyle(.secondary)
        }.insetGroup()
    }
}

private struct AudioEdits: View {
    @ObservedObject var studio: Studio
    let clip: Clip
    var body: some View {
        Group {
            Text("Record voiceover").font(.headline)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "mic.fill").foregroundStyle(Color.minty)
                    DeviceMenu(selected: $studio.micID, devices: studio.devices)
                    Button { studio.refreshDevices() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain)
                }
                Picker("Mode", selection: $studio.replacing) {
                    Text("Add a layer").tag(nil as UUID?)
                    ForEach(clip.audio) { track in Text("Replace " + track.name).tag(Optional(track.id)) }
                }
                Text(studio.replacing == nil ? "Record from the playhead. Use headphones to avoid echoes." :
                        "The chosen track will be silenced only under your new recording.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button { studio.startVoice() } label: { Label("Record from here", systemImage: "record.circle").foregroundStyle(Color.coral) }
                    .buttonStyle(PillStyle())
            }.insetGroup()
            Divider()
            HStack {
                Text("Tracks").font(.headline)
                Spacer()
                Button { studio.pickFiles(audio: true) } label: { Label("Import", systemImage: "plus") }
                    .help("Add an audio file at the playhead")
            }
            ForEach(clip.audio) { track in
                TrackEdit(studio: studio, track: track, clip: clip)
            }
        }.onAppear { studio.refreshDevices() }
    }
}

private struct TrackEdit: View {
    @ObservedObject var studio: Studio
    let track: AudioTrack
    let clip: Clip
    func modify(_ change: (inout AudioTrack) -> Void) {
        studio.edit { clip in
            if let i = clip.audio.firstIndex(where: { $0.id == track.id }) { change(&clip.audio[i]) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button { modify { $0.muted.toggle() } } label: {
                    Image(systemName: track.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .foregroundStyle(track.muted ? Color.secondary : .minty).frame(width: 20)
                }.buttonStyle(.plain).help(track.muted ? "Unmute" : "Mute")
                TextField("Track", text: Binding(get: { track.name }, set: { name in modify { $0.name = name } }))
                    .textFieldStyle(.plain).fontWeight(.medium)
                Button {
                    if studio.replacing == track.id { studio.replacing = nil }
                    studio.edit { $0.audio.removeAll { $0.id == track.id } }
                } label: { Image(systemName: "trash") }.buttonStyle(.plain).help("Remove track from edit")
            }
            Level(title: "Gain", value: Binding(get: { track.volume }, set: { value in modify { $0.volume = value } }), range: 0...4)
                .disabled(track.muted)
            HStack {
                Text("Offset (s)").foregroundStyle(.secondary)
                NumberField(value: track.offset) { value in modify { $0.offset = max(-clip.duration, min(clip.duration, value)) } }
                Button("Here") { modify { $0.offset = studio.player.time } }
            }
            HStack {
                Button("Silence here") {
                    let time = min(max(0, clip.trimEnd - 0.1), studio.player.time)
                    modify { $0.silences.append(TimeSpan(start: time, end: min(clip.trimEnd, time + 2))) }
                }
                Button("Re-record") { studio.replacing = track.id; studio.startVoice() }
                    .help("Replace this section with a new microphone recording")
            }.controlSize(.small)
            ForEach(Array(track.silences.enumerated()), id: \.offset) { index, span in
                HStack {
                    TimeFields(start: span.start, end: span.end, duration: clip.duration) { a,b in
                        modify { if $0.silences.indices.contains(index) { $0.silences[index] = .init(start: a, end: b) } }
                    }
                    Button { modify { $0.silences.remove(at: index) } } label: { Image(systemName: "xmark.circle") }
                        .buttonStyle(.plain).help("Restore this audio")
                }
            }
        }.insetGroup()
    }
}

private struct CaptionEdits: View {
    @ObservedObject var studio: Studio
    let clip: Clip
    var body: some View {
        Group {
            Label("On-device transcription", systemImage: "waveform").font(.headline)
            if let engine = studio.lastRecognizer {
                Text("Transcribed with " + engine.rawValue).font(.caption).foregroundStyle(Color.minty)
            }
            SpeechSettings(studio: studio)
            Menu {
                ForEach(clip.audio) { track in Button(track.name) { studio.transcribe(track) } }
            } label: { Label(clip.captions.isEmpty ? "Transcribe a track" : "Replace from audio", systemImage: "waveform") }
                .disabled(clip.audio.isEmpty || studio.modelState != .installed)
            HStack {
                Button("Save SRT") { studio.saveText(srt: true) }
                Button("Save text") { studio.saveText(srt: false) }
            }.disabled(studio.project.timelineCaptions.isEmpty)
            Divider()
            HStack {
                Text("Captions (\(clip.captions.count))").font(.headline)
                Spacer()
                Button { addCaption() } label: { Label("Add here", systemImage: "plus") }
            }
            ForEach(clip.captions.sorted { $0.start < $1.start }) { cue in
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Button { studio.player.seek(cue.start) } label: {
                            Label(clockText(cue.start, fraction: true), systemImage: "play.circle")
                        }.buttonStyle(.plain).foregroundStyle(Color.periwinkle)
                        Spacer()
                        Button { studio.edit { $0.captions.removeAll { $0.id == cue.id } } } label: {
                            Image(systemName: "trash")
                        }.buttonStyle(.plain)
                    }
                    TextField("Caption", text: Binding(get: { cue.text }, set: { text in modify(cue) { $0.text = text } }),
                              axis: .vertical).lineLimit(1...6).textFieldStyle(.plain)
                    TimeFields(start: cue.start, end: cue.end, duration: clip.duration) { a,b in
                        modify(cue) { $0.start = a; $0.end = b }
                    }
                }.insetGroup().opacity(cue.end <= clip.trimStart || cue.start >= clip.trimEnd ? 0.5 : 1)
            }
        }
    }

    func modify(_ cue: Caption, _ change: (inout Caption) -> Void) {
        studio.edit { clip in
            if let i = clip.captions.firstIndex(where: { $0.id == cue.id }) { change(&clip.captions[i]) }
        }
    }
    func addCaption() {
        let start = min(max(clip.trimStart, clip.trimEnd - 0.2), studio.player.time)
        studio.edit { $0.captions.append(Caption(start: start, end: min(start + 2, clip.trimEnd), text: "New caption")) }
        studio.showCaptions = true
        studio.player.seek(start)
    }
}

private struct NumberField: View {
    let value: Double
    let change: (Double) -> Void
    var body: some View {
        TextField("sec", value: Binding(get: { value }, set: { if $0.isFinite { change($0) } }),
                  format: .number.precision(.fractionLength(0...3)).grouping(.never))
            .monospacedDigit().multilineTextAlignment(.trailing).frame(minWidth: 38)
    }
}

private struct TimeFields: View {
    let start: Double
    let end: Double
    let duration: Double
    let change: (Double, Double) -> Void
    var body: some View {
        HStack(spacing: 6) {
            Text("In").foregroundStyle(.secondary)
            NumberField(value: start) { if $0 >= 0 && $0 < end { change($0, end) } }
            Text("Out").foregroundStyle(.secondary)
            NumberField(value: end) { if $0 > start && $0 <= duration { change(start, $0) } }
            Text("s").foregroundStyle(.secondary)
        }.font(.system(size: 12)).help("Start and end in seconds from the original take")
    }
}

private struct Level: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var scale = false
    var body: some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Slider(value: $value, in: range).controlSize(.small)
            Text(scale ? String(format: "%.1f×", value) : "\(Int((value * 100).rounded()))%")
                .monospacedDigit().frame(width: 43, alignment: .trailing)
        }
    }
}

private extension View {
    func insetGroup() -> some View {
        padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.tile, in: RoundedRectangle(cornerRadius: 12))
    }
}
