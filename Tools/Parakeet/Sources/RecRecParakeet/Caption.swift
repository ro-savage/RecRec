import CoreMedia
import Foundation
import Speech

struct Caption: Encodable, Equatable, Sendable {
    let start: Double
    let end: Double
    let text: String

    /// Parakeet supplies timed words separated by untimed spaces. Keep its
    /// punctuation intact and only split between non-overlapping words.
    static func phrases(_ text: AttributedString, fallback: CMTimeRange) -> [Caption] {
        var result = [Caption]()
        var phrase = ""
        var start: Double?
        var end = 0.0

        func flush() {
            let words = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            let from = start ?? fallback.start.seconds
            let to = start == nil ? fallback.end.seconds : end
            if !words.isEmpty, from.isFinite, to.isFinite, to > max(0, from) {
                result.append(Caption(start: max(0, from), end: to, text: words))
            }
            phrase = ""
            start = nil
            end = 0
        }

        for run in text.runs {
            let word = String(text[run.range].characters)
            if let time = run.audioTimeRange, time.start.isNumeric, time.end.isNumeric {
                let from = time.start.seconds
                let to = time.end.seconds
                if let first = start, from >= end,
                   from - end > 0.75 || to - first > 4 || phrase.count + word.count > 58 {
                    flush()
                }
                start = start ?? from
                end = max(end, to)
            }
            phrase += word
        }
        flush()
        return result
    }
}
