import AVFoundation
import XCTest
import RecCore
@testable import RecRec

final class SpeechTests: XCTestCase {
    func testModelSelectionRespectsLanguageAndOverride() throws {
        let english = URL(fileURLWithPath: "/bundle/ggml-base.en.bin")
        let universal = URL(fileURLWithPath: "/bundle/ggml-base.bin")
        let custom = URL(fileURLWithPath: "/local/ggml-small.en-q5_1.bin")
        let models = WhisperTranscript.Models(installed: [], english: english, multilingual: universal)
        XCTAssertEqual(models.forLanguage("en"), english)
        XCTAssertEqual(models.forLanguage("es"), universal)
        let local = WhisperTranscript.Models(installed: [custom], english: english, multilingual: universal)
        XCTAssertEqual(local.forLanguage("en"), custom)
        XCTAssertEqual(local.forLanguage("fr"), universal)
        let force = WhisperTranscript.Models(override: custom, installed: [], english: english, multilingual: universal)
        XCTAssertEqual(force.forLanguage("en"), custom)
        XCTAssertNil(force.forLanguage("fr"))
    }

    func testSavedEnglishRecording() async throws {
        try await verifyRecording(voice: "Samantha", language: "en",
            speech: "Good morning everyone. Today we are going to record a video about music.",
            expected: ["morning", "video", "music"])
    }

    func testSavedSpanishRecording() async throws {
        try await verifyRecording(voice: "Paulina", language: "es",
            speech: "Hola, buenos días. Esta es una prueba de audio en español. Hoy vamos a grabar la pantalla.",
            expected: ["hola", "audio", "pantalla"])
    }

    private func verifyRecording(voice: String, language: String, speech: String, expected: [String]) async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let prepared = root.appendingPathComponent(".build/whisper")
        let cli = prepared.appendingPathComponent("whisper-cli")
        let model = prepared.appendingPathComponent(language == "en" ? "ggml-base.en.bin" : "ggml-base.bin")
        let files = FileManager.default
        guard files.isExecutableFile(atPath: cli.path), files.isReadableFile(atPath: model.path) else {
            throw XCTSkip("Run scripts/prepare-whisper.sh for the offline recognition integration test.")
        }
        let ffmpeg = try XCTUnwrap(Renderer.executable(named: "ffmpeg"))
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let source = folder.appendingPathComponent("Synthetic speech.aiff")
        let recording = folder.appendingPathComponent("Recorded mic.m4a")
        func run(_ url: URL, _ args: [String]) throws {
            let task = Process()
            task.executableURL = url
            task.arguments = args
            task.standardInput = FileHandle.nullDevice
            try task.run()
            task.waitUntilExit()
            guard task.terminationStatus == 0 else { throw RecError("Could not prepare synthetic speech.") }
        }
        try run(URL(fileURLWithPath: "/usr/bin/say"), ["-v", voice, "-r", "160", "-o", source.path, speech])
        try run(ffmpeg, ["-nostdin", "-v", "error", "-i", source.path, "-ar", "48000", "-c:a", "aac", recording.path])
        let recognizer = WhisperTranscript(cli: cli, ffmpeg: ffmpeg, model: model, language: language)
        let captions = try await recognizer.decode(recording)
        let words = captions.map(\.text).joined(separator: " ").lowercased()
        for word in expected { XCTAssertTrue(words.contains(word), words) }
        let duration = try await AVURLAsset(url: recording).load(.duration).seconds
        XCTAssertTrue(captions.allSatisfy { $0.start >= 0 && $0.end > $0.start && $0.start < duration })
        XCTAssertEqual(try files.contentsOfDirectory(atPath: folder.path).count, 2)
    }

    func testWhisperTimingAndFiltering() throws {
        let json = Data("""
        {"transcription":[
            {"offsets":{"from":320,"to":2100},"text":"   Welcome! "},
            {"offsets":{"from":2200,"to":2500},"text":"[BLANK_AUDIO]"},
            {"offsets":{"from":2600,"to":2600},"text":"Zero duration"}]}
        """.utf8)
        let cues = try WhisperTranscript.parse(json)
        XCTAssertEqual(cues.map(\.text), ["Welcome!"])
        XCTAssertEqual(cues.first?.start, 0.32)
        XCTAssertEqual(cues.first?.end, 2.1)
        XCTAssertThrowsError(try WhisperTranscript.parse(Data("{}".utf8)))
    }

    // Synthetic stereo PCM for exercising the same CoreMedia path as a real
    // recording without ever opening a microphone or requesting permissions.
    private func sample(at second: Int, interleaved: Bool, silent: Bool) throws -> CMSampleBuffer {
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000,
                                                channels: 2, interleaved: interleaved))
        let pcm = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
        pcm.frameLength = pcm.frameCapacity
        let channels = try XCTUnwrap(pcm.floatChannelData)
        for i in 0..<16_000 {
            channels[0][i * pcm.stride] = silent ? 0 : 0.6
            channels[interleaved ? 0 : 1][i * pcm.stride + (interleaved ? 1 : 0)] = 0
        }
        let timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 16_000),
                                        presentationTimeStamp: CMTime(value: Int64(second), timescale: 1),
                                        decodeTimeStamp: .invalid)
        let buffer = try CMSampleBuffer(dataBuffer: nil, formatDescription: format.formatDescription,
                                       numSamples: 16_000, sampleTimings: [timing],
                                       sampleSizes: [Int(format.streamDescription.pointee.mBytesPerFrame)])
        XCTAssertEqual(CMSampleBufferSetDataBufferFromAudioBufferList(buffer, blockBufferAllocator: nil,
                        blockBufferMemoryAllocator: nil, flags: 0, bufferList: pcm.audioBufferList), noErr)
        XCTAssertEqual(CMSampleBufferSetDataReady(buffer), noErr)
        return buffer
    }

    func testVoiceoverBeginsAtFirstSampleAndPreservesFilename() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("Voice take 1.m4a")
        let track = VoiceTrack(url: url)
        for index in 0..<2 {
            let buffer = try sample(at: 8421 + index, interleaved: true, silent: false)
            let timed = try XCTUnwrap(track.append(buffer))
            XCTAssertEqual(timed.presentationTimeStamp.seconds, Double(index))
            try await Task.sleep(for: .milliseconds(50))
        }
        let duration = try await track.finish()
        XCTAssertEqual(duration, 2, accuracy: 0.001)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [url.lastPathComponent])
        let asset = AVURLAsset(url: url)
        let actual = try await asset.load(.duration).seconds
        XCTAssertEqual(actual, 2, accuracy: 0.025)
    }
}
