import CoreMedia
import Foundation
import Speech
import XCTest
@testable import RecRecParakeet

final class CaptionTests: XCTestCase {
    private func word(_ string: String, _ start: Int64, _ end: Int64) -> AttributedString {
        var text = AttributedString(string)
        text.audioTimeRange = CMTimeRange(start: CMTime(value: start, timescale: 100),
                                          end: CMTime(value: end, timescale: 100))
        return text
    }

    func testTimingPunctuationAndPauses() {
        var text = word("Good", 20, 50)
        text += AttributedString(" ")
        text += word("morning", 50, 80)
        text += AttributedString("! ")
        text += word("Welcome.", 190, 240)
        XCTAssertEqual(Caption.phrases(text, fallback: .invalid), [
            Caption(start: 0.2, end: 0.8, text: "Good morning!"),
            Caption(start: 1.9, end: 2.4, text: "Welcome.")
        ])
    }

    func testSplitsLongResultsButKeepsOverlappingWordsTogether() {
        let first = String(repeating: "x", count: 56)
        var text = word(first, 0, 100)
        text += word(" More", 100, 200)
        text += word(" words", 200, 499)
        text += word(" together", 498, 510)
        text += word(" later", 510, 565)
        XCTAssertEqual(Caption.phrases(text, fallback: .invalid), [
            Caption(start: 0, end: 1, text: first),
            Caption(start: 1, end: 5.1, text: "More words together"),
            Caption(start: 5.1, end: 5.65, text: "later")
        ])
    }

    func testUntimedTextAndEmptyOutput() throws {
        let range = CMTimeRange(start: CMTime(value: 2, timescale: 1), end: CMTime(value: 5, timescale: 1))
        let captions = Caption.phrases(AttributedString("   Thank you. "), fallback: range)
        let json = try JSONEncoder().encode(captions)
        let decoded = try JSONSerialization.jsonObject(with: json) as? [[String: Any]]
        XCTAssertEqual(decoded?.count, 1)
        XCTAssertEqual(decoded?.first?["text"] as? String, "Thank you.")
        XCTAssertEqual(decoded?.first?["start"] as? Double, 2)
        XCTAssertEqual(decoded?.first?["end"] as? Double, 5)
        XCTAssertTrue(Caption.phrases(AttributedString(" "), fallback: range).isEmpty)
        XCTAssertTrue(Caption.phrases(AttributedString("Untimed"), fallback: .invalid).isEmpty)
    }
}
