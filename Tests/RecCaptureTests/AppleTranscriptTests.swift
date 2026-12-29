import AVFoundation
import RecCore
import Speech
import XCTest
@testable import RecRec

final class AppleTranscriptTests: XCTestCase {
    func testTimedRunsKeepPunctuationAndSplitAtPauses() throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("Apple timed transcription requires macOS 26.") }
        func word(_ value: String, _ start: Int64, _ end: Int64) -> AttributedString {
            var text = AttributedString(value)
            text.audioTimeRange = CMTimeRange(start: CMTime(value: start, timescale: 100),
                                              end: CMTime(value: end, timescale: 100))
            return text
        }
        var transcript = word("Good", 20, 50)
        transcript += word(" morning", 50, 80)
        transcript += AttributedString("!")
        transcript += word(" 今天", 190, 230)
        transcript += word("好。", 230, 260)
        let captions = AppleTranscript.phrases(transcript, fallback: .invalid)
        XCTAssertEqual(captions.map(\.text), ["Good morning!", "今天好。"])
        XCTAssertEqual(captions.map(\.start), [0.2, 1.9])
        XCTAssertEqual(captions.map(\.end), [0.8, 2.6])
    }

    func testUntimedTextUsesResultRange() throws {
        guard #available(macOS 26.0, *) else { throw XCTSkip("Apple timed transcription requires macOS 26.") }
        let range = CMTimeRange(start: CMTime(value: 2, timescale: 1), end: CMTime(value: 5, timescale: 1))
        let captions = AppleTranscript.phrases(AttributedString("  Good morning. "), fallback: range)
        XCTAssertEqual(captions.first?.start, 2)
        XCTAssertEqual(captions.first?.end, 5)
        XCTAssertEqual(captions.first?.text, "Good morning.")
        XCTAssertTrue(AppleTranscript.phrases(AttributedString(" "), fallback: range).isEmpty)
    }

    func testSavedAudioWithExistingEnglishModel() async throws {
        let locale = Locale(identifier: "en_NZ")
        guard #available(macOS 26.0, *), SpeechTranscriber.isAvailable,
              let match = await SpeechTranscriber.supportedLocale(equivalentTo: locale),
              await SpeechTranscriber.installedLocales.contains(where: {
                  $0.identifier(.bcp47) == match.identifier(.bcp47)
              }) else { throw XCTSkip("No preinstalled New Zealand English model. Test never installs one.") }
        let state = await AppleTranscript.availability(locale: locale)
        XCTAssertEqual(state, .installed)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).aiff")
        defer { try? FileManager.default.removeItem(at: file) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", "Samantha", "-r", "160", "-o", file.path,
                         "Good morning everyone. Today we are going to record a video about music."]
        try say.run()
        say.waitUntilExit()
        XCTAssertEqual(say.terminationStatus, 0)

        let cues = try await AppleTranscript.transcribe(url: file, locale: locale)
        let text = cues.map(\.text).joined(separator: " ").lowercased()
        XCTAssertTrue(text.contains("morning") && text.contains("music"), text)
        XCTAssertTrue(cues.allSatisfy { $0.start >= 0 && $0.end > $0.start })
        XCTAssertTrue(zip(cues, cues.dropFirst()).allSatisfy { $0.end <= $1.start })
    }
}
