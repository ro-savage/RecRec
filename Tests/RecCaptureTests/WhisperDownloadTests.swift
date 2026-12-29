import Foundation
import XCTest
@testable import RecRec

/// Intercept every request in the isolated test session. No network, model
/// download, or writes to Application Support are required.
private final class WhisperFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        let status = url.lastPathComponent == "http.bin" ? 404 : 200
        let pending = url.lastPathComponent == "slow.bin"
        let data = Data((url.lastPathComponent == "corrupt.bin" ? "xyz" : "abc").utf8)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Length": String(pending ? 4_194_304 : data.count)])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if pending {
            client?.urlProtocol(self, didLoad: Data(repeating: 3, count: 2_097_152))
            return
        }
        client?.urlProtocol(self, didLoad: data.prefix(1))
        client?.urlProtocol(self, didLoad: data.suffix(2))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private final class ProgressValues: @unchecked Sendable {
    private let lock = NSLock()
    private var values = [Double]()
    var all: [Double] { lock.withLock { values } }
    func append(_ value: Double) { lock.withLock { values.append(value) } }
}

final class WhisperDownloadTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let digest = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [WhisperFixture.self]
        return URLSession(configuration: config)
    }()

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }
    override func tearDownWithError() throws {
        session.invalidateAndCancel()
        try FileManager.default.removeItem(at: directory)
    }

    func testLocaleSelectsOnlyOnePinnedModel() throws {
        let english = WhisperDownload.model(for: Locale(identifier: "en_NZ"))
        let spanish = WhisperDownload.model(for: Locale(identifier: "es_ES"))
        XCTAssertEqual(english.fileName, "ggml-base.en.bin")
        XCTAssertEqual(spanish.fileName, "ggml-base.bin")
        for artifact in [english, spanish] {
            XCTAssertEqual(artifact.url.scheme, "https")
            XCTAssertEqual(artifact.url.host, "huggingface.co")
            XCTAssertEqual(artifact.url.deletingLastPathComponent().lastPathComponent.count, 40)
            let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .deletingLastPathComponent().deletingLastPathComponent()
            let prepared = root.appendingPathComponent(".build/whisper/\(artifact.fileName)")
            if FileManager.default.fileExists(atPath: prepared.path) { try artifact.verify(prepared) }
        }
    }

    func testVerifiedDownloadKeepsExistingModelsAndReusesItsOwnFile() async throws {
        let artifact = WhisperDownload(fileName: "ok.bin", bytes: 3, sha256: digest)
        let original = directory.appendingPathComponent("other.bin")
        try Data([1, 2]).write(to: original)
        let progress = ProgressValues()
        try await artifact.install(in: directory, session: session) { progress.append($0) }
        XCTAssertEqual(progress.all.first, 0)
        XCTAssertEqual(progress.all.last, 1)
        XCTAssertTrue(progress.all.contains { $0 > 0 && $0 < 1 })
        XCTAssertEqual(progress.all.sorted(), progress.all)
        XCTAssertEqual(try Data(contentsOf: directory.appendingPathComponent("ok.bin")), Data("abc".utf8))
        XCTAssertEqual(try Data(contentsOf: original), Data([1, 2]))
        let repeated = ProgressValues()
        try await artifact.install(in: directory, session: session) { repeated.append($0) }
        XCTAssertEqual(repeated.all, [1])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(), ["ok.bin", "other.bin"])
    }

    func testCorruptTruncatedAndFailedDownloadsLeaveNoFiles() async throws {
        for name in ["corrupt.bin", "truncated.bin", "http.bin"] {
            let artifact = WhisperDownload(fileName: name, bytes: name == "truncated.bin" ? 4 : 3, sha256: digest)
            do {
                try await artifact.install(in: directory, session: session) { _ in }
                XCTFail("Installed \(name)")
            } catch {
                if name == "http.bin" { XCTAssertTrue(error.localizedDescription.contains("404")) }
                if name == "corrupt.bin" { XCTAssertTrue(error.localizedDescription.contains("verification failed")) }
                if name == "truncated.bin" { XCTAssertTrue(error.localizedDescription.contains("size")) }
            }
            XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        }
    }

    func testInFlightCancellationDiscardsPartialTransfer() async throws {
        let artifact = WhisperDownload(fileName: "slow.bin", bytes: 4_194_304, sha256: digest)
        let began = expectation(description: "Receiving model bytes")
        let task = Task {
            try await artifact.install(in: directory, session: session) { fraction in
                if fraction >= 0.5 { began.fulfill() }
            }
        }
        await fulfillment(of: [began], timeout: 2)
        task.cancel()
        do { try await task.value; XCTFail("Incomplete transfer succeeded") }
        catch is CancellationError {}
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    func testCancellationAndConflictingFileDoNotInstall() async throws {
        let artifact = WhisperDownload(fileName: "ok.bin", bytes: 3, sha256: digest)
        let target = directory.appendingPathComponent("ok.bin")
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try await artifact.install(in: directory, session: session) { _ in }
        }
        do { try await task.value; XCTFail("Install ran after cancellation") }
        catch is CancellationError {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        try Data("xyz".utf8).write(to: target)
        do {
            try await artifact.install(in: directory, session: session) { _ in }
            XCTFail("Replaced existing file")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: target), Data("xyz".utf8))
    }
}
