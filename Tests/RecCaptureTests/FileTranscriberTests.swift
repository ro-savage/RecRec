import XCTest
import RecCore
@testable import RecRec

final class FileTranscriberTests: XCTestCase {
    let file = URL(fileURLWithPath: "/tmp/untouched.m4a")
    let english = Locale(identifier: "en_NZ")

    @MainActor func testDefaultNeverSilentlyChoosesAnOptionalEngine() async throws {
        let selected = Studio().speechEngine
        XCTAssertEqual(selected, .apple)
        var service = FileTranscriber()
        service.appleStatus = { _ in .unavailable }
        service.parakeetStatus = { XCTFail("Apple should not query Parakeet"); return .installed }
        service.whisper = { _, _ in XCTFail("Whisper requires a separate choice"); return [] }
        do {
            _ = try await service.run(file, locale: english, engine: selected) { _ in }
            XCTFail("Apple model was unavailable")
        } catch is RecError {}
    }

    @MainActor func testEachEngineUsesOnlyTheSelectedRecognizer() async throws {
        var service = FileTranscriber()
        service.appleStatus = { _ in .installed }
        service.parakeetStatus = { .installed }
        service.hasWhisper = { _ in true }
        service.apple = { _, _ in [Caption(start: 0, end: 1, text: "Apple Speech")] }
        service.parakeet = { _, _ in [Caption(start: 0, end: 1, text: "Parakeet Unified")] }
        service.whisper = { _, _ in [Caption(start: 0, end: 1, text: "Whisper")] }
        for engine in [SpeechEngine.apple, .parakeet, .whisper] {
            let cues = try await service.run(file, locale: english, engine: engine) { XCTAssertEqual($0, engine) }
            XCTAssertEqual(cues.first?.text, engine.rawValue)
        }
    }

    @MainActor func testMissingModelAndWrongLanguageDoNotStartParakeet() async throws {
        var service = FileTranscriber()
        service.parakeetStatus = { .needsDownload }
        service.parakeet = { _, _ in XCTFail("Must require explicit download"); return [] }
        for language in [english, Locale(identifier: "es_ES")] {
            do {
                _ = try await service.run(file, locale: language, engine: .parakeet) { _ in XCTFail("Not ready") }
                XCTFail("No installed model for the language")
            } catch is RecError {}
        }
        service.parakeetStatus = { .installed }
        let status = try await service.status(of: .parakeet, locale: Locale(identifier: "es_ES"))
        guard case .unavailable = status else { return XCTFail("English only") }
    }

    @MainActor func testAppleFailureOrCancellationDoesNotFallBack() async throws {
        var service = FileTranscriber()
        service.appleStatus = { _ in .installed }
        service.whisper = { _, _ in XCTFail("No automatic fallback"); return [] }
        service.parakeet = { _, _ in XCTFail("No automatic fallback"); return [] }
        service.apple = { _, _ in throw RecError("Unavailable") }
        do {
            _ = try await service.run(file, locale: english, engine: .apple) { _ in }
            XCTFail("Missing failure")
        } catch is RecError {}
        service.apple = { _, _ in throw CancellationError() }
        do {
            _ = try await service.run(file, locale: english, engine: .apple) { _ in }
            XCTFail("Missing cancellation")
        } catch is CancellationError {}
    }

    func testParakeetOutputPreservesWordTimingAndFiltersEmptyCues() throws {
        let data = Data("""
        [{"start":-0.02,"end":0.5,"text":" Hey! "},{"start":0.63,"end":2.3,"text":"Test."},
         {"start":3,"end":3,"text":"Invalid"},{"start":4,"end":5,"text":" "}]
        """.utf8)
        let cues = try ParakeetTranscript.parse(data)
        XCTAssertEqual(cues.map(\.text), ["Hey!", "Test."])
        XCTAssertEqual(cues.map(\.start), [0, 0.63])
        XCTAssertEqual(cues.map(\.end), [0.5, 2.3])
        XCTAssertThrowsError(try ParakeetTranscript.parse(Data("{}".utf8)))
    }

    func testParakeetStatusDoesNotDownloadAnAbsentModel() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let executable = root.appendingPathComponent(".build/ParakeetHelper/release/recrec-parakeet")
        guard #available(macOS 26, *), FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw XCTSkip("Build the Parakeet helper for this offline integration test.")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = ParakeetTranscript(executable: executable, modelHome: directory)
        let status = try await model.status()
        #if arch(arm64)
        XCTAssertEqual(status, .needsDownload)
        #endif
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("hub/models--mattt--parakeet-unified-en-0.6b-coreml/snapshots").path))
    }
}
