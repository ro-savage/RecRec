import AVFoundation
import RecCore
import XCTest
@testable import RecRec

final class PreviewTests: XCTestCase {
    /// Decode the preview mix itself. Looking at the volume parameters alone
    /// misses AVFoundation's interpolation between isolated gain changes.
    @MainActor
    func testOffsetsGainAndOverlappingPunchIns() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let process = Process()
        guard let ffmpeg = Renderer.executable(named: "ffmpeg") else {
            throw XCTSkip("FFmpeg is required to generate the preview fixture.")
        }
        process.executableURL = ffmpeg
        process.currentDirectoryURL = dir
        process.arguments = [
            "-v", "error", "-f", "lavfi", "-i", "color=red:s=320x180:r=30:d=3",
            "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000:duration=3",
            "-c:v", "libx264", "-c:a", "aac", "tone.mp4"
        ]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)

        let clip = Clip(name: "Mix", video: "tone.mp4", duration: 3, trimStart: 0.1, trimEnd: 2.7, audio: [
            AudioTrack(file: "tone.mp4", name: "Early", volume: 0.5, offset: -2.6),
            AudioTrack(file: "tone.mp4", name: "Late", volume: 2, offset: 0.6, silences: [
                .init(start: 1.3, end: 1.8), .init(start: 1.1, end: 1.4)
            ]),
            AudioTrack(file: "tone.mp4", name: "Muted", muted: true)
        ])
        let item = try await PreviewComposition.item(for: clip, in: dir)
        XCTAssertEqual(item.forwardPlaybackEndTime.seconds, 2.7, accuracy: 0.001)
        let tracks = try await item.asset.loadTracks(withMediaType: .audio)
        XCTAssertEqual(tracks.count, 2)
        let reader = try AVAssetReader(asset: item.asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000.0, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false
        ])
        output.audioMix = item.audioMix
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? RecError("Failed to read preview audio.") }

        var peaks = Array(repeating: Float.zero, count: 30)
        while let sample = output.copyNextSampleBuffer(), let block = sample.dataBuffer {
            var samples = Array(repeating: Float.zero, count: sample.numSamples)
            let status = samples.withUnsafeMutableBytes { bytes in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes.count, destination: bytes.baseAddress!)
            }
            XCTAssertEqual(status, noErr)
            for (index, value) in samples.enumerated() {
                let tenth = Int((sample.presentationTimeStamp.seconds + Double(index) / 48_000) * 10)
                if peaks.indices.contains(tenth) { peaks[tenth] = max(peaks[tenth], abs(value)) }
            }
        }
        XCTAssertEqual(reader.status, .completed)
        XCTAssertGreaterThan(peaks[2], 0.04)
        XCTAssertLessThan(peaks[5], 0.001)
        XCTAssertEqual(peaks[8], 4 * peaks[2], accuracy: 0.04)
        XCTAssertLessThan(peaks[12], 0.001)
        XCTAssertLessThan(peaks[16], 0.001)
        XCTAssertEqual(peaks[20], peaks[8], accuracy: 0.02)
    }
}
