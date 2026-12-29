import AVFoundation
import RecCore
import SwiftUI

struct ClipPreview: View {
    @ObservedObject var player: ClipPlayer
    @Binding var clip: Clip
    let showCaptions: Bool

    @GestureState private var drag: CGSize = .zero
    @State private var overCamera = false

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let time = player.time
            let zoom = clip.zooms.last { $0.start <= time && time < $0.end }
            ZStack(alignment: .bottom) {
                Color.black
                VideoSurface(player: player.screen, zoom: zoom)
                    .allowsHitTesting(false)

                if let camera = clip.camera, camera.visible, size.width > 0, size.height > 0 {
                    cameraOverlay(camera, in: size)
                }

                if showCaptions, let cue = activeCaption(at: time) {
                    Text(verbatim: cue.text)
                        .font(.system(size: size.height * 0.044, weight: .semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, size.height * 0.023)
                        .padding(.vertical, size.height * 0.011)
                        .background(.black.opacity(0.77), in: RoundedRectangle(cornerRadius: size.height * 0.012))
                        .frame(maxWidth: size.width * 0.84 + size.height * 0.046)
                        .padding(.bottom, size.height * 0.060)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
    }

    private func activeCaption(at time: Double) -> Caption? {
        clip.captions.filter {
            $0.start <= time && time < $0.end && !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.sorted { $0.start < $1.start }.last
    }

    private func cameraOverlay(_ camera: CameraOverlay, in size: CGSize) -> some View {
        let placement = camera.position(at: player.time)
        func center(_ translation: CGSize) -> CGPoint {
            let x = CameraOverlay.clampedCenter(placement.x + translation.width / size.width, size: camera.size)
            let y = CameraOverlay.clampedCenter(placement.y + translation.height / size.height, size: camera.size)
            return CGPoint(x: x * size.width, y: y * size.height)
        }

        return VideoSurface(player: player.camera, fill: true)
            .frame(width: camera.size * size.width, height: camera.size * size.height)
            .overlay(Rectangle().strokeBorder(.white.opacity(overCamera ? 0.85 : 0), lineWidth: 2))
            .contentShape(Rectangle())
            .onHover { overCamera = $0 }
            .help("Drag to move the camera")
            .accessibilityLabel("Camera overlay")
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .updating($drag) { value, translation, _ in translation = value.translation }
                .onEnded { value in
                    let point = center(value.translation)
                    var updated = camera
                    updated.place(x: point.x / size.width, y: point.y / size.height, at: player.time)
                    clip.camera = updated
                })
            .position(center(drag))
    }
}

private struct VideoSurface: NSViewRepresentable {
    let player: AVPlayer
    var zoom: Zoom?
    var fill = false

    func makeNSView(context: Context) -> SurfaceView { SurfaceView() }

    func updateNSView(_ surface: SurfaceView, context: Context) {
        if surface.video.player !== player { surface.video.player = player }
        if surface.fill != fill || surface.zoom != zoom {
            surface.fill = fill
            surface.zoom = zoom
            surface.needsLayout = true
        }
    }

    static func dismantleNSView(_ surface: SurfaceView, coordinator: ()) {
        surface.video.player = nil
    }

    final class SurfaceView: NSView {
        let video = AVPlayerLayer()
        var fill = false
        var zoom: Zoom?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = true
            layer?.addSublayer(video)
            video.backgroundColor = NSColor.black.cgColor
        }

        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }

            video.videoGravity = fill ? .resizeAspectFill : .resizeAspect
            video.masksToBounds = true

            guard let zoom else {
                video.frame = bounds
                return
            }
            // The edit uses top-left canvas coordinates. AppKit layer space
            // starts at bottom left. Crop the fitted canvas, including its bars.
            let scale = zoom.scale
            func origin(_ center: Double) -> Double {
                min(1 - 1 / scale, max(0, center - 0.5 / scale))
            }
            let width = bounds.width * scale
            let height = bounds.height * scale
            video.frame = CGRect(x: -width * origin(zoom.x), y: -height * origin(1 - zoom.y),
                                 width: width, height: height)
        }
    }
}
