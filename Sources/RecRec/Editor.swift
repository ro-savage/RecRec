import SwiftUI
import AVFoundation
import RecCore

struct Editor: View {
    @ObservedObject var studio: Studio
    @ObservedObject var player: ClipPlayer
    var dubbing: Bool { studio.mode == .dubbing }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                if let clip = studio.clip {
                    let binding = Binding(get: { studio.clip ?? clip }, set: { new in
                        if studio.selected == clip.id { studio.edit { $0 = new } }
                    })
                    ZStack {
                        Color.black.opacity(0.24)
                        ClipPreview(player: player, clip: binding, showCaptions: studio.showCaptions)
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .shadow(color: Color.black.opacity(0.5), radius: 10, y: 4)
                            .padding(16).disabled(dubbing)
                        if let error = player.error {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .padding().background(Color.panel, in: RoundedRectangle(cornerRadius: 12)).padding()
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    transport(clip)
                    Timeline(clip: clip, player: player).disabled(dubbing).padding(.horizontal, 22).padding(.bottom, 15)
                } else {
                    ContentUnavailableView {
                        Label("Add a take", systemImage: "film.stack")
                    } description: {
                        Text("Record a new take or import movies into this project.")
                    } actions: {
                        Button("Import movies") { studio.pickFiles() }.buttonStyle(PillStyle(fill: .accent))
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                Divider()
                Takes(studio: studio).disabled(dubbing)
            }
            Divider()
            InspectorPane(studio: studio)
                .frame(width: 305).background(Color.panel).disabled(dubbing)
        }
    }

    @ViewBuilder func transport(_ clip: Clip) -> some View {
        HStack(spacing: 15) {
            if dubbing {
                Circle().fill(Color.coral).frame(width: 10, height: 10)
                Text("Recording voiceover").fontWeight(.medium)
                Text(studio.started, style: .timer).monospacedDigit().frame(width: 60)
                Spacer()
                Button { studio.stopVoice() } label: { Label("Stop and save", systemImage: "stop.fill") }
                    .buttonStyle(PillStyle(fill: Color.coral)).keyboardShortcut(.space, modifiers: [])
            } else {
                Button { player.seek(clip.trimStart) } label: { Image(systemName: "backward.end.fill") }.help("Go to start")
                Button { studio.togglePlay() } label: {
                    Image(systemName: player.playing ? "pause.fill" : "play.fill")
                        .frame(width: 34, height: 34).background(Color.accent, in: Circle())
                }.keyboardShortcut(.space, modifiers: []).help("Play or pause (Space)")
                Button { player.seek(min(clip.trimEnd, player.time + 1 / 30)) } label: { Image(systemName: "forward.frame.fill") }
                    .help("Next frame")
                HStack(spacing: 7) {
                    Text(clockText(player.time, fraction: true))
                    Text("/  " + clockText(clip.duration, fraction: true)).foregroundStyle(.secondary)
                }.font(.system(size: 13, weight: .medium, design: .monospaced))
                Spacer()
                if !clip.captions.isEmpty {
                    Button { studio.showCaptions.toggle() } label: {
                        Image(systemName: "captions.bubble.fill").foregroundStyle(studio.showCaptions ? Color.periwinkle : .secondary)
                    }.help("Toggle preview captions")
                }
                Button { studio.split() } label: { Label("Split", systemImage: "scissors") }
                    .disabled(player.time < clip.trimStart + 0.1 || player.time > clip.trimEnd - 0.1)
                    .help("Split at the playhead (⌘B)")
                Button { studio.inspector = .audio; studio.replacing = nil; studio.startVoice() } label: {
                    Label("Voiceover", systemImage: "mic.fill")
                }.buttonStyle(PillStyle())
            }
        }.buttonStyle(.plain).padding(.horizontal, 22).frame(height: 58)
    }
}

private struct Timeline: View {
    let clip: Clip
    @ObservedObject var player: ClipPlayer

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let size = clip.length / clip.duration * w
            let x = clip.trimStart / clip.duration * w
            let head = player.time / clip.duration * w
            ZStack(alignment: .topLeading) {
                Canvas { context, bounds in
                    for i in 0...40 {
                        let offset = Double(i) / 40 * bounds.width
                        context.fill(Path(CGRect(x: offset, y: 16, width: 1, height: i % 10 == 0 ? 7 : 3)), with: .color(.white.opacity(0.32)))
                        if i % 10 == 0 {
                            let label = Text(clockText(Double(i) / 40 * clip.duration, fraction: clip.duration < 10))
                                .font(.system(size: 10, weight: .medium, design: .monospaced)).foregroundColor(.secondary)
                            context.draw(label, at: CGPoint(x: offset, y: 6), anchor: i == 0 ? .leading : i == 40 ? .trailing : .center)
                        }
                    }
                    for zoom in clip.zooms {
                        let rect = CGRect(x: zoom.start / clip.duration * bounds.width, y: 29,
                                          width: (zoom.end - zoom.start) / clip.duration * bounds.width, height: 18)
                        context.fill(Path(roundedRect: rect, cornerRadius: 4), with: .color(.periwinkle.opacity(0.38)))
                    }
                    for caption in clip.captions {
                        let rect = CGRect(x: caption.start / clip.duration * bounds.width, y: 53,
                                          width: max(1, (caption.end - caption.start) / clip.duration * bounds.width - 1), height: 5)
                        context.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(.minty.opacity(0.85)))
                    }
                }
                RoundedRectangle(cornerRadius: 6).fill(Color.accent.opacity(0.15)).frame(height: 36).offset(y: 25)
                RoundedRectangle(cornerRadius: 6).fill(Color.accent.opacity(0.2))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.periwinkle, lineWidth: 1.5))
                    .frame(width: size, height: 36).offset(x: x, y: 25)
                if size > 88 {
                    Label(clip.name, systemImage: "film").font(.system(size: 11, weight: .medium))
                        .lineLimit(1).frame(width: size - 22, alignment: .leading).offset(x: x + 11, y: 36)
                }
                Rectangle().fill(.white).frame(width: 2, height: 48).offset(x: head - 1, y: 16)
                RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 10, height: 8).offset(x: head - 5, y: 14)
            }.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { event in
                player.seek(event.location.x / w * clip.duration)
            }).help("Drag to scrub the take. Purple marks zooms and green marks captions.")
        }.frame(height: 64)
    }
}

private struct Takes: View {
    @ObservedObject var studio: Studio
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("Takes").font(.headline)
                Text("\(studio.project.clips.count)  ·  \(clockText(studio.project.duration)) total").foregroundStyle(.secondary)
                Spacer()
                if let index = studio.index {
                    Button { studio.arrange(-1) } label: { Image(systemName: "arrow.left") }
                        .disabled(index == 0).help("Move earlier")
                    Button { studio.arrange(1) } label: { Image(systemName: "arrow.right") }
                        .disabled(index + 1 == studio.project.clips.count).help("Move later")
                    Button { studio.remove() } label: { Image(systemName: "trash") }.help("Remove take from edit")
                    Divider().frame(height: 14)
                }
                Button { studio.pickFiles() } label: { Label("Import", systemImage: "plus") }
            }.buttonStyle(.plain)
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(studio.project.clips) { item in
                            Button { studio.select(item.id) } label: {
                                HStack(spacing: 10) {
                                    if let url = studio.directory?.appendingPathComponent(item.video) {
                                        Thumbnail(url: url, start: item.trimStart)
                                    }
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(item.name).lineLimit(1).fontWeight(.medium)
                                        Text(clockText(item.length, fraction: true)).monospacedDigit().foregroundStyle(.secondary).font(.caption)
                                    }.frame(width: 94, alignment: .leading)
                                }.padding(7).background(studio.selected == item.id ? Color.accent.opacity(0.19) : Color.tile, in: RoundedRectangle(cornerRadius: 11))
                                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(studio.selected == item.id ? Color.periwinkle : Color.line, lineWidth: 1.5))
                            }.buttonStyle(.plain).id(item.id)
                        }
                    }.padding(.bottom, 3)
                }.scrollIndicators(.hidden)
                .onChange(of: studio.selected) { _, id in if let id { reader.scrollTo(id, anchor: .center) } }
                .onChange(of: studio.index) { _, _ in if let id = studio.selected { reader.scrollTo(id, anchor: .center) } }
            }.frame(height: 65)
        }.padding(.horizontal, 22).padding(.vertical, 14).background(Color.panel)
    }
}

private struct Thumbnail: View {
    let url: URL
    let start: Double
    @State var image: CGImage?
    var body: some View {
        ZStack {
            Color.black
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() }
        }.frame(width: 78, height: 46).clipShape(RoundedRectangle(cornerRadius: 6))
        .task(id: "\(url.path)-\(start)") {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 260, height: 160)
            if let result = try? await generator.image(at: CMTime(seconds: start, preferredTimescale: 600)), !Task.isCancelled {
                image = result.image
            }
        }
    }
}
