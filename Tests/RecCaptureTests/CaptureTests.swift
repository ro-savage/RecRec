import AVFoundation
import XCTest
@testable import RecRec

/// Exercises the recording pipeline with generated pixels and audio. This
/// never enumerates a screen, opens a capture device or asks for permission.
final class CaptureTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("Capture-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory { try FileManager.default.removeItem(at: directory) }
    }

    func testStaticScreenLastsUntilStop() async throws {
        let sink = CaptureSink(directory: directory, tracks: [.screen, .system])
        let start = CMClockGetTime(CMClockGetHostTimeClock())
        try sink.queue.sync { sink.receive(try frame(at: start), from: .screen) }
        try await sink.waitForScreen()
        let result = try await sink.finish(at: start + CMTime(value: 61, timescale: 1))
        XCTAssertEqual(result.duration, 61, accuracy: 0.01)
        XCTAssertEqual(result.warnings.count, 1)
        XCTAssertTrue(try XCTUnwrap(result.warnings.first).contains("system.m4a"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["screen.mp4"])
        let asset = AVURLAsset(url: directory.appendingPathComponent("screen.mp4"))
        let frame = try await AVAssetImageGenerator(asset: asset).image(at: CMTime(value: 60, timescale: 1))
        XCTAssertEqual(frame.image.width, 320)
    }

    func testSeparateFilesAndDelayedMicrophone() async throws {
        let tracks: Set<CaptureTrack> = [.screen, .camera, .mic, .system]
        let sink = CaptureSink(directory: directory, tracks: tracks)
        let start = CMClockGetTime(CMClockGetHostTimeClock())
        func time(_ index: Int) -> CMTime { start + CMTime(value: Int64(index), timescale: 50) }
        try sink.queue.sync {
            sink.receive(try frame(at: time(-1)), from: .camera)
            sink.receive(try frame(at: start), from: .screen)
        }
        try await sink.waitForScreen()
        // Mic opens late and loses 100 ms mid-take. System audio is continuous.
        for index in 0..<50 {
            try sink.queue.sync {
                if index >= 10 && !(25..<30).contains(index) {
                    sink.receive(try tone(at: time(index), rate: 44_100, channels: 1), from: .mic)
                }
                sink.receive(try tone(at: time(index), rate: 48_000, channels: 2), from: .system)
                if index % 5 == 0 { sink.receive(try frame(at: time(index)), from: .camera) }
            }
            // Give the real-time encoder a chance to drain its queue.
            try await Task.sleep(for: .milliseconds(4))
        }
        let end = time(50)
        sink.stopAccepting(after: end)
        let result = try await sink.finish(at: end)
        XCTAssertTrue(result.warnings.isEmpty, result.warnings.joined(separator: ", "))
        for track in tracks {
            let asset = AVURLAsset(url: directory.appendingPathComponent(track.filename))
            let duration = try await asset.load(.duration).seconds
            XCTAssertEqual(duration, 1, accuracy: 0.025, track.filename)
            let media = try await asset.loadTracks(withMediaType: track.isVideo ? .video : .audio)
            XCTAssertEqual(media.count, 1)
        }

        let file = try AVAudioFile(forReading: directory.appendingPathComponent("mic.m4a"))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 48_000))
        try file.read(into: buffer)
        let audio = try XCTUnwrap(buffer.floatChannelData?[0])
        guard buffer.frameLength > 40_000 else { return XCTFail("Mic track ended early") }
        func peak(_ start: Int) -> Float {
            (start..<(start + 480)).reduce(0) { max($0, abs(audio[$1])) }
        }
        XCTAssertLessThan(peak(4_800), 0.001)     // before first mic sample
        XCTAssertGreaterThan(peak(14_400), 0.1)
        XCTAssertLessThan(peak(26_400), 0.001)    // packet loss
        XCTAssertGreaterThan(peak(36_000), 0.1)
    }

    private func frame(at time: CMTime) throws -> CMSampleBuffer {
        var pixels: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, nil, &pixels), kCVReturnSuccess)
        let image = try XCTUnwrap(pixels)
        CVPixelBufferLockBaseAddress(image, [])
        memset(try XCTUnwrap(CVPixelBufferGetBaseAddress(image)), 127, CVPixelBufferGetDataSize(image))
        CVPixelBufferUnlockBaseAddress(image, [])
        var format: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image,
                                                                    formatDescriptionOut: &format), noErr)
        let timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        return try CMSampleBuffer(imageBuffer: image, formatDescription: XCTUnwrap(format), sampleTiming: timing)
    }

    private func tone(at time: CMTime, rate: Int, channels: Int) throws -> CMSampleBuffer {
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: Double(rate),
                                                 channels: AVAudioChannelCount(channels)))
        let frames = rate / 50
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
        pcm.frameLength = AVAudioFrameCount(frames)
        let data = try XCTUnwrap(pcm.floatChannelData)
        for i in 0..<channels {
            for j in 0..<frames { data[i][j] = Float(0.25 * sin(1000 * Double.pi * Double(j) / Double(rate))) }
        }
        let timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: CMTimeScale(rate)),
                                        presentationTimeStamp: time, decodeTimeStamp: .invalid)
        let sample = try CMSampleBuffer(dataBuffer: nil, formatDescription: format.formatDescription, numSamples: frames,
                                         sampleTimings: [timing], sampleSizes: [4])
        XCTAssertEqual(CMSampleBufferSetDataBufferFromAudioBufferList(sample, blockBufferAllocator: nil,
                         blockBufferMemoryAllocator: nil, flags: 0, bufferList: pcm.audioBufferList), noErr)
        XCTAssertEqual(CMSampleBufferSetDataReady(sample), noErr)
        return sample
    }
}
