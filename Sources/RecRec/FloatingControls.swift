import SwiftUI
import AVFoundation
import RecCore

@MainActor final class FloatingControls: NSObject, NSWindowDelegate {
    private var controls: NSPanel?
    private var countdownPanel: NSPanel?
    private var camera: NSPanel?
    private var status: NSStatusItem?
    private var sourceRect = CGRect.zero
    private weak var studio: Studio?
    private var placement: CameraOverlay?
    private var dragIndex: Int?
    private var origin = ContinuousClock.now

    private func place(on source: CGRect) -> CGRect {
        let screenTop = NSScreen.screens.first?.frame.maxY ?? 0
        sourceRect = CGRect(x: source.minX, y: screenTop - source.maxY, width: source.width, height: source.height)
        return NSScreen.screens.max {
            area($0.frame.intersection(sourceRect)) < area($1.frame.intersection(sourceRect))
        }?.visibleFrame ?? sourceRect
    }

    func showCountdown(studio: Studio, source: CaptureSource, timer: RecordingCountdown,
                       preview: AVCaptureVideoPreviewLayer? = nil) {
        let visible = place(on: source.frame)
        if countdownPanel == nil {
            let frame = CGRect(x: visible.midX - 213, y: visible.midY - 42, width: 426, height: 84)
            let window = panel(frame: frame)
            window.level = .statusBar
            window.title = "RecRec countdown"
            window.contentView = NSHostingView(rootView: CountdownPanel(timer: timer, source: source.title) {
                [weak studio] in studio?.stopTake()
            }.preferredColorScheme(.dark))
            countdownPanel = window
            window.orderFrontRegardless()
        }
        if let preview {
            let panel = showCamera(preview, in: visible)
            panel.contentView?.toolTip = "Drag to set your camera’s starting position"
        }
    }

    func hideCountdown() {
        countdownPanel?.close()
        countdownPanel = nil
    }

    func show(studio: Studio, source: CGRect, preview: AVCaptureVideoPreviewLayer?) {
        self.studio = studio
        self.origin = .now
        placement = nil
        dragIndex = nil
        let visible = place(on: source)
        let size = CGSize(width: 226, height: 50)
        let bar = panel(frame: CGRect(x: visible.midX - size.width / 2, y: visible.minY + 22, width: size.width, height: size.height))
        bar.contentView = NSHostingView(rootView: RecordingBar(studio: studio).preferredColorScheme(.dark))
        bar.orderFrontRegardless()
        controls = bar
        if let layer = preview {
            // The last countdown drop is the initial position. Begin collecting
            // timed moves only once the recording is running.
            let bubble = showCamera(layer, in: visible)
            bubble.contentView?.toolTip = "Drag to move your camera while recording"
            let point = Self.position(bubble.frame, on: sourceRect)
            placement = CameraOverlay(file: "camera.mp4", x: point.x, y: point.y, size: point.size)
            bubble.delegate = self
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "  Stop RecRec"
        item.button?.image = NSImage(systemSymbolName: "stop.circle.fill", accessibilityDescription: "Stop recording")
        item.button?.contentTintColor = .systemRed
        item.button?.target = self; item.button?.action = #selector(stop)
        item.button?.imagePosition = .imageLeading
        status = item
    }

    private func showCamera(_ layer: AVCaptureVideoPreviewLayer, in visible: CGRect) -> NSPanel {
        if let camera, camera.contentView?.layer === layer { return camera }
        removeCamera()
        let units = min(20, max(10, round(sourceRect.height * 0.20 / 9)))
        let width = units * 16, height = units * 9
        let x = max(visible.minX + 18, min(visible.maxX - width - 18, sourceRect.maxX - width - 24))
        let y = min(visible.maxY - height - 18, max(visible.minY + 22, sourceRect.minY + 24))
        let bubble = panel(frame: CGRect(x: x, y: y, width: width, height: height))
        bubble.hasShadow = false
        bubble.isMovableByWindowBackground = false
        let view = CameraPreview(frame: CGRect(x: 0, y: 0, width: width, height: height))
        view.willDrag = { [weak self] in
            guard let self else { return }
            self.dragIndex = self.placement?.moves?.count ?? 0
        }
        layer.videoGravity = .resizeAspectFill
        layer.cornerRadius = 0; layer.masksToBounds = true
        layer.borderColor = NSColor.white.withAlphaComponent(0.68).cgColor
        layer.borderWidth = 2
        view.wantsLayer = true; view.layer = layer
        bubble.contentView = view
        bubble.orderFrontRegardless()
        camera = bubble
        return bubble
    }

    private func removeCamera() {
        camera?.delegate = nil
        camera?.contentView = nil
        camera?.close()
        camera = nil
    }

    private func area(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }

    private func panel(frame: CGRect) -> NSPanel {
        let window = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.level = .floating; window.isOpaque = false; window.backgroundColor = .clear
        window.isReleasedWhenClosed = false; window.isMovableByWindowBackground = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        return window
    }

    @objc private func stop() { studio?.stopTake() }

    func windowDidMove(_ notification: Notification) {
        // performDrag returns before Window Server applies the new frame.
        guard let window = notification.object as? NSWindow, window === camera else { return }
        markPosition()
    }

    private func markPosition() {
        guard let camera, var overlay = placement else { return }
        let elapsed = origin.duration(to: .now).components
        let time = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        let point = Self.position(camera.frame, on: sourceRect)
        let previous = overlay.position(at: time)
        guard time > previous.time, point.x != previous.x || point.y != previous.y else { return }
        var moves = overlay.moves ?? []
        let move = CameraMove(time: time, x: point.x, y: point.y)
        // A single drag can emit multiple notifications. Keep one editable drop.
        if let dragIndex, moves.indices.contains(dragIndex) { moves[dragIndex] = move }
        else { moves.append(move) }
        overlay.moves = moves
        placement = overlay
    }

    func close() -> CameraOverlay? {
        markPosition()
        hideCountdown()
        removeCamera()
        dragIndex = nil
        studio = nil
        controls?.close(); controls = nil
        if let status { NSStatusBar.system.removeStatusItem(status) }
        status = nil
        defer { placement = nil }
        return placement
    }

    static func position(_ frame: CGRect, on source: CGRect) -> (x: Double, y: Double, size: Double) {
        let h = max(1, source.height, source.width * 9 / 16)
        let w = h * 16 / 9
        let size = min(0.48, max(0.08, frame.height / h))
        let x = 0.5 + (frame.midX - source.midX) / w
        let y = 0.5 - (frame.midY - source.midY) / h
        return (CameraOverlay.clampedCenter(x, size: size),
                CameraOverlay.clampedCenter(y, size: size), size)
    }
}

private final class CameraPreview: NSView {
    var willDrag: (() -> Void)?
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        willDrag?()
        window?.performDrag(with: event)
    }
}

private struct CountdownPanel: View {
    @ObservedObject var timer: RecordingCountdown
    let source: String
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 13) {
            ZStack {
                if timer.preparing {
                    ProgressView().controlSize(.regular)
                } else {
                    Circle().stroke(.white.opacity(0.12), lineWidth: 4)
                    Circle().trim(from: 0, to: Double(timer.remaining) / Double(RecordingCountdown.seconds))
                        .stroke(Color.coral, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90)).animation(.linear(duration: 0.24), value: timer.remaining)
                    Text("\(timer.remaining)").font(.system(size: 22, weight: .bold, design: .rounded)).monospacedDigit()
                }
            }.frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(timer.preparing ? "Opening camera…" : "Recording in \(timer.remaining)s")
                    .font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.88)
                Text(source).font(.caption).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button("Start now") { timer.startNow() }.buttonStyle(.bordered).controlSize(.large)
                .disabled(timer.preparing)
            Button(action: cancel) { Label("Stop", systemImage: "stop.fill") }
                .buttonStyle(.borderedProminent).tint(Color.coral).controlSize(.large)
                .help("Cancel without recording")
        }.padding(.horizontal, 18).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 21))
            .overlay(RoundedRectangle(cornerRadius: 21).strokeBorder(Color.line))
    }
}

private struct RecordingBar: View {
    @ObservedObject var studio: Studio
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "circle.grid.2x2.fill").foregroundStyle(.secondary)
            Circle().fill(Color.coral).frame(width: 9, height: 9)
            Text(studio.started, style: .timer).font(.system(size: 15, weight: .semibold, design: .monospaced)).frame(width: 72)
            Button { studio.stopTake() } label: { Label("Stop", systemImage: "stop.fill") }
                .buttonStyle(.borderedProminent).tint(Color.coral)
        }.padding(10).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.panel.opacity(0.96), in: RoundedRectangle(cornerRadius: 18))
    }
}
