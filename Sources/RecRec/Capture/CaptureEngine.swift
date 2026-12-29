import AppKit
@preconcurrency import AVFoundation
import ScreenCaptureKit

struct CaptureRequest {
    let source: CaptureSource
    let microphone: Bool
    let systemAudio: Bool
    let camera: Bool
    let cursor: Bool
    let clicks: Bool
    let microphoneID: String?
}

struct CaptureFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Camera preview is independent of the screen stream and file writers.
@MainActor protocol RecordingCapture: AnyObject {
    var cameraPreview: AVCaptureVideoPreviewLayer? { get }
    var onError: ((String) -> Void)? { get set }
    var warnings: [String] { get }
    func startPreview(cameraID: String?) async throws -> AVCaptureVideoPreviewLayer
    func stopPreview() async
    func start(_ request: CaptureRequest, in directory: URL, beforeCapture: () -> Void) async throws
    func stop() async throws -> Double
}

@MainActor
final class CaptureEngine: RecordingCapture {
    var onError: ((String) -> Void)?
    private var cameraSession: AVCaptureSession?
    private var cameraOutput: AVCaptureVideoDataOutput?
    private(set) var cameraPreview: AVCaptureVideoPreviewLayer?
    private(set) var warnings: [String] = []

    private let deviceQueue = DispatchQueue(label: "RecRec.cameraSession", qos: .userInitiated)
    private var active: (stream: SCStream, sink: CaptureSink)?
    private var transitioning = false

    static func devices(_ type: AVMediaType) -> [AVCaptureDevice] {
        let types: [AVCaptureDevice.DeviceType] = type == .video
            ? [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera]
            : [.microphone, .external]
        return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: type, position: .unspecified).devices
    }

    func startPreview(cameraID: String?) async throws -> AVCaptureVideoPreviewLayer {
        guard active == nil, !transitioning, cameraSession == nil else {
            throw CaptureFailure("Camera is already in use.")
        }
        transitioning = true
        defer { transitioning = false }
        try Task.checkCancellation()
        try await authorize(.video, name: "Camera")
        try Task.checkCancellation()
        let (session, output) = try prepareCamera(id: cameraID)
        let layer = AVCaptureVideoPreviewLayer(session: session)
        // Configure the session once. Until recording starts only the preview
        // receives video. No data delegate, audio input or file exists yet.
        do {
            try await setRunning(session, true)
            try Task.checkCancellation()
        } catch {
            try? await setRunning(session, false)
            throw error
        }
        cameraSession = session
        cameraOutput = output
        cameraPreview = layer
        return layer
    }

    func stopPreview() async {
        cameraOutput?.setSampleBufferDelegate(nil, queue: nil)
        if let session = cameraSession { try? await setRunning(session, false) }
        cameraPreview = nil
        cameraOutput = nil
        cameraSession = nil
    }

    func start(_ request: CaptureRequest, in directory: URL, beforeCapture: () -> Void) async throws {
        guard active == nil, !transitioning else { throw CaptureFailure("Capture is already in progress.") }
        transitioning = true
        defer { transitioning = false }
        warnings = []
        if request.microphone {
            try await authorize(.audio, name: "Microphone")
            guard device(.audio, id: request.microphoneID) != nil else {
                throw CaptureFailure("Microphone unavailable. Choose another input or disable the mic.")
            }
        }
        var tracks: Set<CaptureTrack> = [.screen]
        if request.microphone { tracks.insert(.mic) }
        if request.systemAudio { tracks.insert(.system) }
        if request.camera { tracks.insert(.camera) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let sink = CaptureSink(directory: directory, tracks: tracks, isWindow: request.source.isWindow)
        let config = configuration(for: request)
        let stream = SCStream(filter: request.source.filter, configuration: config, delegate: sink)
        try stream.addStreamOutput(sink, type: .screen, sampleHandlerQueue: sink.queue)
        if request.microphone { try stream.addStreamOutput(sink, type: .microphone, sampleHandlerQueue: sink.queue) }
        if request.systemAudio { try stream.addStreamOutput(sink, type: .audio, sampleHandlerQueue: sink.queue) }

        var started = false
        do {
            if request.camera {
                guard let session = cameraSession, session.isRunning, let cameraOutput else {
                    throw CaptureFailure("Camera disconnected. Check the camera or turn it off before recording.")
                }
                sink.cameraSession = session
                cameraOutput.setSampleBufferDelegate(sink, queue: sink.queue)
            }
            try Task.checkCancellation()
            beforeCapture()
            try await stream.startCapture()
            started = true
            try await sink.waitForScreen()
            try Task.checkCancellation()
            try sink.activate { [weak self, weak sink] message in
                Task { @MainActor in
                    guard let self, let sink, self.active?.sink === sink, !self.transitioning else { return }
                    self.onError?(message)
                }
            }
            active = (stream, sink)
        } catch {
            if started { try? await stream.stopCapture() }
            cameraOutput?.setSampleBufferDelegate(nil, queue: nil)
            sink.cancel()
            throw error
        }
    }

    func stop() async throws -> Double {
        guard let capture = active, !transitioning else { throw CaptureFailure("No recording is running.") }
        transitioning = true
        defer {
            active = nil
            transitioning = false
        }
        let end = CMClockGetTime(CMClockGetHostTimeClock())
        capture.sink.stopAccepting(after: end)
        // A system stop or a closed window can leave a perfectly usable take.
        // Always drain the writers even when the stream is already gone.
        do { try await capture.stream.stopCapture() }
        catch { warnings.append(error.localizedDescription) }
        await stopPreview()
        let result = try await capture.sink.finish(at: end)
        warnings += result.warnings
        return result.duration
    }

    private func authorize(_ type: AVMediaType, name: String) async throws {
        guard await AVCaptureDevice.requestAccess(for: type) else {
            throw CaptureFailure("Allow RecRec in System Settings → Privacy & Security → \(name), or turn off this input.")
        }
    }

    private func device(_ type: AVMediaType, id: String?) -> AVCaptureDevice? {
        guard let id, !id.isEmpty else { return AVCaptureDevice.default(for: type) }
        guard let device = AVCaptureDevice(uniqueID: id), device.hasMediaType(type) else { return nil }
        return device
    }

    private func configuration(for request: CaptureRequest) -> SCStreamConfiguration {
        let config = SCStreamConfiguration()
        let filter = request.source.filter
        let size = filter.contentRect.size
        let width = max(size.width * CGFloat(filter.pointPixelScale), 1)
        let height = max(size.height * CGFloat(filter.pointPixelScale), 1)
        // Keep Retina detail within a 4K H.264 envelope, including portrait displays.
        let scale = min(1, 3840 / max(width, height), 2160 / min(width, height))
        config.width = max(16, Int(width * scale) / 2 * 2)
        config.height = max(16, Int(height * scale) / 2 * 2)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.queueDepth = 5
        config.pixelFormat = kCVPixelFormatType_32BGRA // required for native click rings
        config.colorSpaceName = CGColorSpace.sRGB
        config.scalesToFit = true
        config.preservesAspectRatio = true
        config.ignoreShadowsSingleWindow = true
        config.shouldBeOpaque = true
        config.showsCursor = request.cursor
        config.showMouseClicks = request.clicks
        config.capturesAudio = request.systemAudio
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        config.captureMicrophone = request.microphone
        if request.microphone, let id = request.microphoneID, !id.isEmpty {
            config.microphoneCaptureDeviceID = id
        }
        return config
    }

    private func prepareCamera(id: String?) throws -> (AVCaptureSession, AVCaptureVideoDataOutput) {
        guard let camera = device(.video, id: id) else {
            throw CaptureFailure("Camera unavailable. Choose another camera or disable it.")
        }
        let session = AVCaptureSession()
        let input = try AVCaptureDeviceInput(device: camera)
        guard session.canAddInput(input) else { throw CaptureFailure("Could not connect to the camera.") }
        session.addInput(input)
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        guard session.canAddOutput(output) else { throw CaptureFailure("Could not start camera video.") }
        session.addOutput(output)
        return (session, output)
    }

    private func setRunning(_ session: AVCaptureSession, _ running: Bool) async throws {
        let success = await withCheckedContinuation { continuation in
            deviceQueue.async {
                if running { session.startRunning() } else { session.stopRunning() }
                continuation.resume(returning: session.isRunning == running)
            }
        }
        if !success { throw CaptureFailure("Camera is busy or disconnected.") }
    }
}
