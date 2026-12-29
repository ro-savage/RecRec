import AVFoundation
import Foundation

/// Each punch-in owns a new file. Recording starts at the first sample, before
/// the editor begins playback, so opening a Bluetooth mic won't cut off a take.
@MainActor
final class VoiceRecorder {
    var onError: ((String) -> Void)?
    private var input: VoiceInput?
    private var busy = false

    func start(url: URL, microphoneID: String?) async throws {
        guard !busy, input == nil else { throw VoiceError.busy }
        busy = true
        defer { busy = false }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw VoiceError.permission }
        let next = VoiceInput(url: url, onError: onError)
        do {
            try await next.open(microphoneID: microphoneID)
            input = next
        } catch {
            await next.shutdown()
            throw error
        }
    }

    func stop() async throws -> Double {
        guard !busy, let input else { throw VoiceError.noAudio }
        self.input = nil
        busy = true
        defer { busy = false }
        await input.shutdown()
        return try await input.finish()
    }
}

private enum VoiceError: LocalizedError {
    case permission, missing, busy, noAudio

    var errorDescription: String? {
        switch self {
        case .permission: "Allow RecRec to use the microphone in System Settings → Privacy & Security."
        case .missing: "The selected microphone is unavailable. Check the connection or choose another input."
        case .busy: "The microphone is already recording."
        case .noAudio: "No audio arrived from the microphone. Check the device and try again."
        }
    }
}

private final class VoiceInput: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private let track: VoiceTrack
    private var observers: [NSObjectProtocol] = []
    private let onError: ((String) -> Void)?

    // AVCaptureSession start/stop are blocking operations. Keep them off the
    // main thread and off the serial queue that consumes the captured buffers.
    private let buffers = DispatchQueue(label: "RecRec.voiceover.samples", qos: .userInitiated)
    private var started: CheckedContinuation<Void, Error>?
    private var failure: Error?

    init(url: URL, onError: ((String) -> Void)?) {
        self.track = VoiceTrack(url: url)
        self.onError = onError
        super.init()
    }

    func open(microphoneID: String?) async throws {
        let device = microphoneID.map { AVCaptureDevice(uniqueID: $0) } ?? AVCaptureDevice.default(for: .audio)
        guard let device, device.hasMediaType(.audio) else { throw VoiceError.missing }
        let source = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(source) else { throw VoiceError.missing }
        session.addInput(source)
        guard session.canAddOutput(output) else { throw VoiceError.missing }
        session.addOutput(output)
        output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVNumberOfChannelsKey: 1,
                                AVSampleRateKey: 48_000, AVLinearPCMIsFloatKey: true,
                                AVLinearPCMBitDepthKey: 32, AVLinearPCMIsNonInterleaved: false,
                                AVLinearPCMIsBigEndianKey: false]
        output.setSampleBufferDelegate(self, queue: buffers)
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) {
                [weak self] _ in self?.interrupted()
            },
            center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification, object: device, queue: nil) {
                [weak self] _ in self?.interrupted()
            }
        ]

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            started = continuation
            session.startRunning()
            buffers.asyncAfter(deadline: .now() + 8) { [weak self] in
                guard let self, started != nil else { return }
                fail(VoiceError.noAudio)
            }
        }
    }

    private func interrupted() {
        buffers.async { [weak self] in
            guard let self else { return }
            if started != nil {
                fail(VoiceError.missing)
            } else if let onError {
                // Let the editor stop playback and finalize samples captured
                // before the device disconnected.
                DispatchQueue.main.async { onError(VoiceError.missing.localizedDescription) }
            }
        }
    }

    func shutdown() async {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        session.stopRunning()
        output.setSampleBufferDelegate(nil, queue: nil)
        await withCheckedContinuation { continuation in
            buffers.async { [self] in
                if failure != nil { track.cancel() }
                continuation.resume()
            }
        }
    }

    func finish() async throws -> Double {
        if let failure { throw failure }
        return try await track.finish()
    }

    private func fail(_ error: Error) {
        guard failure == nil else { return }
        failure = error
        if let started {
            self.started = nil
            started.resume(throwing: error)
        } else if let onError {
            DispatchQueue.main.async { onError(error.localizedDescription) }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard failure == nil else { return }
        do {
            guard try track.append(sampleBuffer) != nil else { return }
            started?.resume()
            started = nil
        } catch { fail(error) }
    }
}

/// Normalize device time to this punch-in. The editor applies its timeline
/// offset independently, so dragging the audio never rewrites the recording.
final class VoiceTrack {
    private let url: URL
    private var writer: CaptureWriter?
    private var firstPTS: CMTime?
    private var end = CMTime.zero

    init(url: URL) { self.url = url }

    func append(_ buffer: CMSampleBuffer) throws -> CMSampleBuffer? {
        let pts = buffer.presentationTimeStamp
        guard pts.isNumeric, CMSampleBufferDataIsReady(buffer), buffer.numSamples > 0,
              let rate = buffer.formatDescription?.audioStreamBasicDescription?.mSampleRate, rate > 0 else { return nil }
        let sample = try buffer.retimed(to: pts - (firstPTS ?? pts))
        if writer == nil {
            writer = try CaptureWriter(directory: url.deletingLastPathComponent(), track: .mic,
                                       sample: sample, filename: url.lastPathComponent)
        }
        guard try writer?.append(sample) == true else { return nil }
        if firstPTS == nil { firstPTS = pts }
        let duration = CMTime(value: Int64(sample.numSamples), timescale: CMTimeScale(rate))
        end = sample.presentationTimeStamp + duration
        return sample
    }

    func cancel() { writer?.cancel() }

    func finish() async throws -> Double {
        guard let writer, end > .zero else { throw VoiceError.noAudio }
        try await writer.finish(at: end)
        return end.seconds
    }
}
