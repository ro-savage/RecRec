import AVFoundation
import ScreenCaptureKit

/// All sample callbacks, including the camera, are serialized on queue.
/// File finalization takes exclusive ownership after callbacks are disabled.
final class CaptureSink: NSObject, SCStreamOutput, SCStreamDelegate, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "RecRec.samples", qos: .userInitiated)
    weak var cameraSession: AVCaptureSession?
    private var onFailure: ((String) -> Void)?

    private let directory: URL
    private let tracks: Set<CaptureTrack>
    private let isWindow: Bool
    private var writers: [CaptureTrack: CaptureWriter] = [:]
    private var offsets: [CaptureTrack: CMTime] = [:]
    private var origin: CMTime?
    private var stopTime: CMTime?
    private var closed = false
    private var failure: CaptureFailure?
    private var firstFrame: CheckedContinuation<Void, Error>?
    private var warmCamera: CMSampleBuffer?

    init(directory: URL, tracks: Set<CaptureTrack>, isWindow: Bool = false) {
        self.directory = directory
        self.tracks = tracks
        self.isWindow = isWindow
    }

    /// Check for a startup error and enable runtime notifications atomically.
    /// A failing camera can otherwise race the very first screen frame.
    func activate(onFailure: @escaping (String) -> Void) throws {
        try queue.sync {
            if let failure { throw failure }
            self.onFailure = onFailure
        }
    }

    func waitForScreen() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                if let failure = self.failure { continuation.resume(throwing: failure) }
                else if self.origin != nil { continuation.resume() }
                else {
                    self.firstFrame = continuation
                    self.queue.asyncAfter(deadline: .now() + 8) { [weak self] in
                        guard let self, self.firstFrame != nil else { return }
                        self.fail("No video received. Check the selected window or display and try again.")
                    }
                }
            }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { self.fail(error.localizedDescription) }
    }

    func streamDidBecomeInactive(_ stream: SCStream) {
        if isWindow { queue.async { self.fail("The captured window closed.") } }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        switch type {
        case .screen:
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false)
                    as? [[SCStreamFrameInfo: Any]],
                  let raw = attachments.first?[.status] as? Int,
                  let status = SCFrameStatus(rawValue: raw),
                  status == .complete || status == .started, sample.imageBuffer != nil else { return }
            receive(sample, from: .screen)
        case .audio: receive(sample, from: .system)
        case .microphone: receive(sample, from: .mic)
        @unknown default: break
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        receive(sample, from: .camera, clock: cameraSession?.synchronizationClock)
    }

    func receive(_ sample: CMSampleBuffer, from track: CaptureTrack, clock: CMClock? = nil) {
        guard !closed, failure == nil, sample.isValid, sample.dataReadiness == .ready,
              sample.numSamples > 0, tracks.contains(track) else { return }
        if origin == nil && track != .screen {
            if track == .camera { warmCamera = sample }
            return
        }
        let hostClock = CMClockGetHostTimeClock()
        let pts = sample.presentationTimeStamp
        guard pts.isNumeric else { return }
        var time = clock.map { CMSyncConvertTime(pts, from: $0, to: hostClock) } ?? pts
        // Some input drivers supply a device-relative clock. Anchor those
        // once on arrival, preserving spacing between subsequent buffers.
        if offsets[track] == nil {
            let difference = CMClockGetTime(hostClock) - time
            offsets[track] = abs(difference.seconds) > 2 ? difference : .zero
        }
        time = time + (offsets[track] ?? .zero)
        if let stopTime, time > stopTime { return }
        let elapsed = time - (origin ?? time)
        guard elapsed >= .zero else { return }
        do {
            // Hold the first camera image through a slow camera startup.
            // Otherwise players may shift the entire camera track earlier.
            let firstCameraFrame = track == .camera && writers[track] == nil
            let timed = try sample.retimed(to: firstCameraFrame ? .zero : elapsed)
            if writers[track] == nil {
                writers[track] = try CaptureWriter(directory: directory, track: track, sample: timed)
            }
            let appended = try writers[track]?.append(timed) == true
            if track == .screen, origin == nil, appended {
                origin = time
                firstFrame?.resume()
                firstFrame = nil
                if let camera = warmCamera {
                    warmCamera = nil
                    receive(try camera.retimed(to: time), from: .camera)
                }
            }
        } catch {
            fail("Could not write \(track.rawValue). \(error.localizedDescription)")
        }
    }

    private func fail(_ message: String) {
        guard !closed, failure == nil else { return }
        let error = CaptureFailure(message)
        failure = error
        if let firstFrame {
            self.firstFrame = nil
            firstFrame.resume(throwing: error)
        } else if origin != nil, stopTime == nil {
            onFailure?(message)
        }
    }

    func stopAccepting(after time: CMTime) {
        queue.async { self.stopTime = time }
    }

    func cancel() {
        queue.sync {
            closed = true
            warmCamera = nil
            for writer in writers.values { writer.cancel() }
        }
    }

    func finish(at time: CMTime) async throws -> (duration: Double, warnings: [String]) {
        queue.sync { closed = true }
        guard let origin else { throw failure ?? CaptureFailure("No video was received.") }
        let duration = max(time - origin, CMTime(value: 1, timescale: 15))
        var warnings: [String] = []
        var screenFailure: Error?
        for track in tracks {
            do {
                guard let writer = writers[track] else { throw CaptureFailure("No samples received.") }
                try await writer.finish(at: duration)
            } catch {
                if track == .screen { screenFailure = error }
                else { warnings.append("\(track.filename) unavailable. \(error.localizedDescription)") }
            }
        }
        if let screenFailure { throw screenFailure }
        let asset = AVURLAsset(url: directory.appendingPathComponent(CaptureTrack.screen.filename))
        let actual = try await asset.load(.duration).seconds
        guard actual.isFinite, actual > 0 else { throw CaptureFailure("The captured video is empty.") }
        return (actual, warnings)
    }
}
