import AppKit
import AVFoundation
import Combine
import RecCore
import ScreenCaptureKit
import XCTest
@testable import RecRec

private final class CountdownSelection: SCContentFilter {
    override var contentRect: CGRect { CGRect(x: 0, y: 0, width: 1280, height: 720) }
    override var includedDisplays: [SCDisplay] { [] }
}

/// Exercise startup without creating an actual camera input or screen stream.
@MainActor private final class PreviewCapture: RecordingCapture {
    var cameraPreview: AVCaptureVideoPreviewLayer?
    var onError: ((String) -> Void)?
    var warnings: [String] = []
    var opening: () async throws -> Void = {}
    var requestedCamera: String?
    var starts = 0

    func startPreview(cameraID: String?) async throws -> AVCaptureVideoPreviewLayer {
        requestedCamera = cameraID
        try await opening()
        let preview = AVCaptureVideoPreviewLayer(session: AVCaptureSession())
        cameraPreview = preview
        return preview
    }

    func stopPreview() async { cameraPreview = nil }

    func start(_ request: CaptureRequest, in directory: URL, beforeCapture: () -> Void) async throws {
        starts += 1
        throw CaptureFailure("Simulated screen startup failure")
    }

    func stop() async throws -> Double { throw CaptureFailure("No live recording") }
}

final class CountdownTests: XCTestCase {
    @MainActor private func waitForSetup(_ studio: Studio) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while studio.locked, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(studio.locked)
        XCTAssertEqual(studio.mode, .setup)
        XCTAssertNil(studio.countdown)
        XCTAssertNil(studio.currentSource)
        XCTAssertNil(studio.capture.cameraPreview)
        XCTAssertTrue(studio.project.clips.isEmpty)
    }

    @MainActor func testCameraPreviewGetsFullCountdownAndCancelReleasesIt() async throws {
        let capture = PreviewCapture()
        let studio = Studio(capture: capture)
        studio.cameraID = "chosen device"
        studio.beginCountdown(for: try CaptureSource(filter: CountdownSelection(), window: false))
        let timer = try XCTUnwrap(studio.countdown)
        XCTAssertTrue(timer.preparing)
        timer.startNow()
        await studio.previewTask?.value
        XCTAssertEqual(capture.requestedCamera, "chosen device")
        XCTAssertFalse(timer.preparing)
        XCTAssertEqual(timer.remaining, 10)
        let preview = try XCTUnwrap(capture.cameraPreview)
        let panel = try XCTUnwrap(NSApplication.shared.windows.first { $0.contentView?.layer === preview })
        XCTAssertTrue(panel.isVisible)
        XCTAssertNil(studio.directory)
        studio.stopTake()
        timer.startNow()
        try await waitForSetup(studio)
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(capture.starts, 0)
        XCTAssertNil(studio.directory)
    }

    @MainActor func testCancellingWhileOpeningCannotRearmCountdown() async throws {
        let capture = PreviewCapture()
        var release: CheckedContinuation<Void, Never>?
        let opening = expectation(description: "Camera request in flight")
        capture.opening = {
            await withCheckedContinuation { continuation in
                release = continuation
                opening.fulfill()
            }
        }
        let studio = Studio(capture: capture)
        studio.beginCountdown(for: try CaptureSource(filter: CountdownSelection(), window: false))
        let timer = try XCTUnwrap(studio.countdown)
        await fulfillment(of: [opening], timeout: 2)
        studio.stopTake()
        release?.resume()
        try await waitForSetup(studio)
        timer.startNow()
        XCTAssertNil(studio.directory)
        XCTAssertEqual(capture.starts, 0)
    }

    @MainActor func testCameraPermissionFailureDoesNotArmOrCreateTake() async throws {
        let capture = PreviewCapture()
        capture.opening = { throw CaptureFailure("Camera unavailable") }
        let studio = Studio(capture: capture)
        studio.beginCountdown(for: try CaptureSource(filter: CountdownSelection(), window: false))
        try await waitForSetup(studio)
        XCTAssertEqual(studio.message, "Camera unavailable")
        XCTAssertNil(studio.directory)
        XCTAssertEqual(capture.starts, 0)
    }

    @MainActor func testStartFailureAfterCountdownTearsDownCamera() async throws {
        let capture = PreviewCapture()
        let studio = Studio(capture: capture)
        studio.directory = FileManager.default.temporaryDirectory
        studio.beginCountdown(for: try CaptureSource(filter: CountdownSelection(), window: false))
        await studio.previewTask?.value
        let layer = try XCTUnwrap(capture.cameraPreview)
        let panel = try XCTUnwrap(NSApplication.shared.windows.first { $0.contentView?.layer === layer })
        studio.countdown?.startNow()
        try await waitForSetup(studio)
        XCTAssertEqual(capture.starts, 1)
        XCTAssertFalse(panel.isVisible)
        XCTAssertEqual(studio.message, "Simulated screen startup failure")
    }


    @MainActor func testCameraIsEnabledByDefaultButIdleBeforeSelection() async {
        let studio = Studio()
        XCTAssertTrue(studio.camera)
        XCTAssertNil(studio.capture.cameraPreview)
        XCTAssertNil(studio.countdown)
    }

    @MainActor func testTenTicksAndSingleStart() async throws {
        let timer = RecordingCountdown()
        var values: [Int] = []
        var starts = 0
        let finished = expectation(description: "Reached zero")
        let observer = timer.$remaining.removeDuplicates().sink { values.append($0) }
        timer.start(tick: .milliseconds(6)) {
            starts += 1
            finished.fulfill()
        }
        XCTAssertEqual(timer.remaining, 10)
        XCTAssertEqual(starts, 0)
        await fulfillment(of: [finished], timeout: 2)
        timer.startNow()
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(values, [10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0])
        observer.cancel()
    }

    @MainActor func testStopPreventsDelayedStartAndSkipOnlyStartsOnce() async throws {
        let timer = RecordingCountdown()
        var starts = 0
        timer.start(tick: .milliseconds(5)) { starts += 1 }
        timer.cancel()
        timer.startNow()
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(starts, 0)
        timer.start(tick: .milliseconds(5)) { starts += 1 }
        timer.startNow()
        timer.startNow()
        XCTAssertEqual(starts, 1)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(starts, 1)
    }

    @MainActor func testStopDuringSourceCountdownRestoresSetupWithoutATake() async throws {
        let app = NSApplication.shared
        let studio = Studio()
        studio.camera = false
        let selection = try CaptureSource(filter: CountdownSelection(), window: false)
        let delegate = RecDelegate()
        delegate.studio = studio
        studio.beginCountdown(for: selection)
        defer { if studio.countdown != nil { studio.stopTake() } }
        let panel = try XCTUnwrap(app.windows.first { $0.title == "RecRec countdown" })
        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertGreaterThan(panel.level.rawValue, NSWindow.Level.normal.rawValue)
        XCTAssertTrue(studio.locked)
        XCTAssertFalse(delegate.applicationShouldTerminateAfterLastWindowClosed(app))
        XCTAssertEqual(studio.countdown?.remaining, 10)
        studio.stopTake()
        XCTAssertFalse(panel.isVisible)
        XCTAssertNil(studio.countdown)
        XCTAssertNil(studio.currentSource)
        XCTAssertNil(studio.directory)
        XCTAssertTrue(studio.project.clips.isEmpty)
        XCTAssertNil(studio.transcriptionTask)
        XCTAssertFalse(studio.locked)
        XCTAssertEqual(studio.mode, .setup)
    }

    @MainActor func testSavingTakePrecedesRecognitionAndCancelKeepsMedia() async throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: directory.appendingPathComponent("take"), withIntermediateDirectories: true)
        defer { try? files.removeItem(at: directory) }
        let mic = AudioTrack(file: "take/mic.m4a", name: "Microphone")
        let clip = Clip(name: "Test", video: "take/screen.mp4", duration: 5, audio: [mic])
        let url = directory.appendingPathComponent(mic.file)
        try Data([10, 20]).write(to: url)
        try Data().write(to: directory.appendingPathComponent(clip.video))
        var recognizer = FileTranscriber()
        recognizer.appleStatus = { _ in .installed }
        recognizer.apple = { file, _ in
            XCTAssertEqual(file.path, url.path)
            let saved = try Project.read(from: directory)
            XCTAssertEqual(saved.clips, [clip])
            return [Caption(start: 0.5, end: 5.25, text: "This is the saved take.")]
        }
        let studio = Studio(recognizer: recognizer)
        studio.automaticallyTranscribe = true
        studio.directory = directory
        studio.mode = .recording
        studio.busy = "Saving recording…"
        studio.finishTake(clip, warnings: [])
        let task = try XCTUnwrap(studio.transcriptionTask)
        await task.value
        XCTAssertFalse(studio.locked)
        XCTAssertEqual(studio.lastRecognizer, .apple)
        let saved = try Project.read(from: directory)
        XCTAssertEqual(saved.clips[0].captions.first?.end, 5)
        XCTAssertEqual(saved.transcript, "This is the saved take.")
        studio.transcribe(mic)
        let cancelled = try XCTUnwrap(studio.transcriptionTask)
        cancelled.cancel()
        await cancelled.value
        XCTAssertEqual(try Project.read(from: directory), saved)
        XCTAssertEqual(try Data(contentsOf: url), Data([10, 20]))
        XCTAssertNil(studio.message)
        studio.player.unload()
    }

    @MainActor func testSavedTrackChoiceAndFallback() {
        let system = AudioTrack(file: "takes/id/system.m4a", name: "Output")
        let mic = AudioTrack(file: "takes/id/mic.m4a", name: "Input")
        var clip = Clip(name: "Demo", video: "screen.mp4", duration: 3)
        XCTAssertNil(Studio.transcriptionSource(in: clip, preferSystem: false))
        clip.audio = [system]
        XCTAssertEqual(Studio.transcriptionSource(in: clip, preferSystem: false), system)
        clip.audio.append(mic)
        XCTAssertEqual(Studio.transcriptionSource(in: clip, preferSystem: false), mic)
        XCTAssertEqual(Studio.transcriptionSource(in: clip, preferSystem: true), system)
        let studio = Studio()
        studio.mode = .recording
        studio.project.clips = [clip]
        studio.selected = clip.id
        studio.directory = FileManager.default.temporaryDirectory
        studio.transcribe(mic)
        XCTAssertNil(studio.transcriptionTask)
    }
}
