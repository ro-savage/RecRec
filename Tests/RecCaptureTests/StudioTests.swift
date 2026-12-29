import AppKit
import AVFoundation
import ScreenCaptureKit
import XCTest
import RecCore
@testable import RecRec

private final class PreviewScreen: SCContentFilter {
    override var contentRect: CGRect { CGRect(x: 0, y: 0, width: 1280, height: 720) }
    override var includedDisplays: [SCDisplay] { [] }
}

final class StudioTests: XCTestCase {
    @MainActor func testCountdownCameraBecomesInitialPlacementOnTheSamePanel() async throws {
        let studio = Studio()
        let source = try CaptureSource(filter: PreviewScreen(), window: false)
        let preview = AVCaptureVideoPreviewLayer(session: AVCaptureSession())
        let controls = studio.floating
        let timer = RecordingCountdown(preparing: true)
        controls.showCountdown(studio: studio, source: source, timer: timer)
        defer { _ = controls.close() }
        let app = NSApplication.shared
        let countdown = try XCTUnwrap(app.windows.first { $0.title == "RecRec countdown" && $0.isVisible })
        let timerView = try XCTUnwrap(countdown.contentView)
        countdown.setFrameOrigin(CGPoint(x: 120, y: 120))
        let timerOrigin = countdown.frame.origin
        controls.showCountdown(studio: studio, source: source, timer: timer, preview: preview)
        timer.start {}
        defer { timer.cancel() }
        let windows = app.windows
        XCTAssertEqual(windows.filter { $0.title == "RecRec countdown" && $0.isVisible }.count, 1)
        XCTAssertTrue(countdown.contentView === timerView)
        XCTAssertEqual(countdown.frame.origin, timerOrigin)
        let panel = try XCTUnwrap(windows.first { $0.contentView?.layer === preview })
        let view = try XCTUnwrap(panel.contentView)
        XCTAssertTrue(panel.isVisible)
        XCTAssertEqual(panel.frame.width / panel.frame.height, 16.0 / 9, accuracy: 0.01)
        let top = try XCTUnwrap(NSScreen.screens.first?.frame.maxY)
        let initial = panel.frame.origin
        panel.setFrameOrigin(CGPoint(x: 220, y: top - 415))
        panel.setFrameOrigin(CGPoint(x: 160, y: top - 300))
        let positioned = panel.frame
        timer.startNow()
        controls.hideCountdown()
        XCTAssertFalse(countdown.isVisible)
        XCTAssertTrue(panel.isVisible)
        controls.show(studio: studio, source: source.frame, preview: preview)
        XCTAssertTrue(panel.isVisible)
        XCTAssertTrue(panel.contentView === view)
        XCTAssertTrue(view.layer === preview)
        XCTAssertEqual(panel.frame, positioned)
        panel.setFrameOrigin(initial)
        let result = try XCTUnwrap(controls.close())
        XCTAssertEqual(result.x, positioned.midX / 1280, accuracy: 0.001)
        XCTAssertEqual(result.y, (top - positioned.midY) / 720, accuracy: 0.001)
        XCTAssertEqual(result.size, positioned.height / 720, accuracy: 0.001)
        let moves = try XCTUnwrap(result.moves)
        XCTAssertEqual(moves.count, 1)
        XCTAssertGreaterThan(try XCTUnwrap(moves.first?.time), 0)
        XCTAssertFalse(panel.isVisible)
    }

    @MainActor func testCancellingCountdownDismissesCameraWithoutCreatingPlacement() async throws {
        let studio = Studio()
        let source = try CaptureSource(filter: PreviewScreen(), window: false)
        let preview = AVCaptureVideoPreviewLayer(session: AVCaptureSession())
        let controls = studio.floating
        controls.showCountdown(studio: studio, source: source, timer: RecordingCountdown(), preview: preview)
        defer { _ = controls.close() }
        let windows = NSApplication.shared.windows
        let countdown = try XCTUnwrap(windows.first { $0.title == "RecRec countdown" && $0.isVisible })
        let panel = try XCTUnwrap(windows.first { $0.contentView?.layer === preview })
        panel.setFrameOrigin(CGPoint(x: 100, y: 200))
        XCTAssertNil(controls.close())
        XCTAssertFalse(panel.isVisible)
        XCTAssertFalse(countdown.isVisible)
        XCTAssertNil(controls.close())
    }

    @MainActor func testHidingStudioToRecordDoesNotRequestQuit() async {
        let studio = Studio()
        let delegate = RecDelegate()
        delegate.studio = studio
        let app = NSApplication.shared

        studio.busy = "Starting recording…"
        studio.mode = .recording
        XCTAssertFalse(delegate.applicationShouldTerminateAfterLastWindowClosed(app))
        // AppKit can deliver the last-window check after startTake has returned.
        studio.busy = nil
        XCTAssertFalse(delegate.applicationShouldTerminateAfterLastWindowClosed(app))
        studio.mode = .edit
        XCTAssertTrue(delegate.applicationShouldTerminateAfterLastWindowClosed(app))
    }

    @MainActor func testFloatingCameraTracksMovesBeforeStop() async throws {
        let app = NSApplication.shared
        let studio = Studio()
        let session = AVCaptureSession() // Empty session, no device access.
        let preview = AVCaptureVideoPreviewLayer(session: session)
        let bounds = try XCTUnwrap(NSScreen.screens.first?.frame)
        let controls = studio.floating
        controls.show(studio: studio, source: bounds, preview: preview)
        defer { _ = controls.close() }
        let bubble = try XCTUnwrap(app.windows.first {
            $0.contentView?.layer === preview
        })
        XCTAssertTrue(bubble.isVisible)
        XCTAssertEqual(bubble.frame.width / bubble.frame.height, 16.0 / 9, accuracy: 0.01)
        XCTAssertEqual(preview.cornerRadius, 0)
        XCTAssertFalse(bubble.hidesOnDeactivate)
        XCTAssertGreaterThan(bubble.level.rawValue, NSWindow.Level.normal.rawValue)
        XCTAssertGreaterThan(try XCTUnwrap(bubble.contentView?.layer?.bounds.width), 0)

        // Window Server applies the position asynchronously after mouseDown returns.
        let initial = bubble.frame.origin
        bubble.setFrameOrigin(CGPoint(x: bounds.minX + 40, y: bounds.midY))
        bubble.setFrameOrigin(initial)
        let camera = try XCTUnwrap(controls.close())
        XCTAssertTrue(preview.session === session)
        let moves = try XCTUnwrap(camera.moves)
        XCTAssertEqual(moves.count, 2)
        XCTAssertLessThan(try XCTUnwrap(moves.first?.x), camera.x)
        XCTAssertEqual(moves.last?.x, camera.x)
        XCTAssertFalse(bubble.isVisible)
    }

    @MainActor func testPlacementUsesFittedCanvasCoordinates() async throws {
        let source = CGRect(x: -1000, y: 100, width: 800, height: 800)
        let bubble = CGRect(x: -250 - 800.0/9, y: 200, width: 1600.0/9, height: 100)
        let point = FloatingControls.position(bubble, on: source)
        XCTAssertEqual(point.x, 0.5 + 350 / (800.0 * 16 / 9), accuracy: 0.0001)
        XCTAssertEqual(point.y, 0.8125, accuracy: 0.0001)
        XCTAssertEqual(point.size, 0.125, accuracy: 0.0001)
    }

    @MainActor func testClampsRecognitionToTakeAfterDelay() async throws {
        let cues = [Caption(start: 0, end: 2, text: "Hello"), Caption(start: 2, end: 4, text: "world")]
        let late = Studio.clamp(cues, to: 5, offset: 4)
        XCTAssertEqual(late.count, 1)
        XCTAssertEqual(late.first?.start, 4)
        XCTAssertEqual(late.first?.end, 5)
        let early = Studio.clamp(cues, to: 3, offset: -2.2)
        XCTAssertEqual(early.count, 1)
        XCTAssertEqual(early.first?.start, 0)
    }

    @MainActor func testExternalEditsArePreservedWithDraft() async throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: directory) }
        let project = Project(title: "Original")
        try project.save(in: directory)
        let studio = Studio()
        studio.directory = directory
        studio.project = project
        studio.lastSaved = try Data(contentsOf: directory.appendingPathComponent(Project.fileName))
        studio.change(Project(title: "Local edit"))
        try Project(title: "Agent edit").save(in: directory)
        XCTAssertTrue(studio.save())
        XCTAssertEqual(try Project.read(from: directory).title, "Agent edit")
        let draft = try XCTUnwrap(studio.conflict)
        let copy = try JSONDecoder().decode(Project.self, from: Data(contentsOf: draft))
        XCTAssertEqual(copy.title, "Local edit")
        studio.undo(true)
        XCTAssertEqual(studio.project, project)
        studio.undo(false)
        XCTAssertEqual(studio.project.title, "Local edit")
        studio.pendingSave?.cancel()
    }
}
