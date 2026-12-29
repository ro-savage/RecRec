import Foundation
import XCTest
@testable import RecRec

/// Synthetic bytes and a scripted transport. No Google account or network needed.
final class DriveTransferTests: XCTestCase {
    private let movie = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).mp4")
    private let session = "https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable&upload_id=abc"
    private let movieName = "Night \"Drive\".mp4"
    private let folder = "destination_1"
    private let complete = #"{"id":"new-file","parents":["destination_1"],"size":"6"}"#

    override func setUpWithError() throws { try Data("abcdef".utf8).write(to: movie) }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: movie) }

    private func reply(_ status: Int, _ body: String = "", _ headers: [String: String] = [:]) -> (Data, HTTPURLResponse) {
        (Data(body.utf8), HTTPURLResponse(url: URL(string: session)!, statusCode: status,
                                         httpVersion: nil, headerFields: headers)!)
    }

    func testMetadataAndPartialAcknowledgement() async throws {
        var requests = [URLRequest]()
        var values = [Double]()
        let transfer = DriveTransfer { [self] request in
            requests.append(request)
            switch requests.count {
            case 1: return reply(200, "", ["Location": session])
            case 2: return reply(308, "", ["Range": "bytes=0-2"])
            default: return reply(201, complete)
            }
        }
        let id = try await transfer.upload(movie: movie, name: movieName, folderID: folder) { values.append($0) }
        XCTAssertEqual(id, "new-file")
        XCTAssertEqual(values, [0, 0.5, 1])
        XCTAssertEqual(requests.map(\.httpMethod), ["POST", "PUT", "PUT"])
        let start = try XCTUnwrap(requests.first)
        XCTAssertEqual(start.url?.host, "www.googleapis.com")
        XCTAssertEqual(start.url?.path, "/upload/drive/v3/files")
        XCTAssertTrue(start.url?.query?.contains("uploadType=resumable") == true)
        XCTAssertTrue(start.url?.query?.contains("supportsAllDrives=true") == true)
        XCTAssertEqual(start.value(forHTTPHeaderField: "X-Upload-Content-Type"), "video/mp4")
        XCTAssertEqual(start.value(forHTTPHeaderField: "X-Upload-Content-Length"), "6")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(start.httpBody)) as? [String: Any])
        XCTAssertEqual(json["name"] as? String, movieName)
        XCTAssertEqual(json["parents"] as? [String], [folder])
        XCTAssertEqual(requests.last?.url?.absoluteString, session)
        XCTAssertEqual(requests.last?.httpBody, Data("def".utf8))
        XCTAssertEqual(requests.last?.value(forHTTPHeaderField: "Content-Range"), "bytes 3-5/6")
    }

    func testLargeMovieUsesBoundedAlignedChunks() async throws {
        let total = 9 * 1_048_576 + 123
        try Data(repeating: 1, count: total).write(to: movie)
        var received = 0
        var chunks = 0
        let transfer = DriveTransfer { [self] request in
            if request.httpMethod == "POST" { return reply(200, "", ["Location": session]) }
            let count = try XCTUnwrap(request.httpBody).count
            XCTAssertGreaterThan(count, 0)
            XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Range"),
                           "bytes \(received)-\(received + count - 1)/\(total)")
            received += count
            chunks += 1
            if received < total {
                XCTAssertEqual(count % (256 * 1024), 0)
                return reply(308, "", ["Range": "bytes=0-\(received - 1)"])
            }
            return reply(200, complete.replacingOccurrences(of: "6", with: String(total)))
        }
        _ = try await transfer.upload(movie: movie, name: movieName, folderID: folder) { _ in }
        XCTAssertGreaterThan(chunks, 1)
        XCTAssertEqual(received, total)
    }

    func testLostConnectionAndServerErrorQueryOffsetBeforeRetrying() async throws {
        var ranges = [String]()
        let transfer = DriveTransfer { [self] request in
            if request.httpMethod == "POST" { return reply(200, "", ["Location": session]) }
            ranges.append(try XCTUnwrap(request.value(forHTTPHeaderField: "Content-Range")))
            switch ranges.count {
            case 1: throw URLError(.networkConnectionLost)
            case 2:
                XCTAssertTrue(request.httpBody?.isEmpty ?? true)
                return reply(308)
            case 3: return reply(503)
            case 4: return reply(308, "", ["Range": "bytes=0-3"])
            default: return reply(200, complete)
            }
        }
        _ = try await transfer.upload(movie: movie, name: movieName, folderID: folder) { _ in }
        XCTAssertEqual(ranges, ["bytes 0-5/6", "bytes */6", "bytes 0-5/6", "bytes */6", "bytes 4-5/6"])
    }

    func testLostFinalReplyUsesCompletedSessionWithoutReuploading() async throws {
        var calls = 0
        let transfer = DriveTransfer { [self] request in
            calls += 1
            switch calls {
            case 1: return reply(200, "", ["Location": session])
            case 2: throw URLError(.timedOut)
            default:
                XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Range"), "bytes */6")
                XCTAssertEqual(request.httpBody?.count, 0)
                return reply(200, complete)
            }
        }
        let id = try await transfer.upload(movie: movie, name: movieName, folderID: folder) { _ in }
        XCTAssertEqual(id, "new-file")
        XCTAssertEqual(calls, 3)
    }

    func testRejectsUntrustedSessionBeforeSendingAnyBytes() async {
        for location in [
            session.replacingOccurrences(of: "https:", with: "http:"),
            session.replacingOccurrences(of: ".com/", with: ".com.evil.invalid/"),
            session.replacingOccurrences(of: ".com/", with: ".com@invalid.example/"),
            session.replacingOccurrences(of: ".com/", with: ".com:8000/"),
            session.replacingOccurrences(of: "/files?", with: "/../files?"),
            session.replacingOccurrences(of: "/upload/", with: "/unrelated/")
        ] {
            let transfer = DriveTransfer { [self] request in
                XCTAssertEqual(request.httpMethod, "POST")
                return reply(200, "", ["Location": location])
            }
            do {
                _ = try await transfer.upload(movie: movie, name: movieName, folderID: folder) { _ in }
                XCTFail("Accepted an untrusted upload destination")
            } catch {}
        }
    }

    func testInvalidCompletionOrRangeNeverReportsSuccess() async {
        for response in [
            reply(200, "{}"), reply(200, complete.replacingOccurrences(of: "6", with: "5")),
            reply(200, complete.replacingOccurrences(of: folder, with: "wrong")),
            reply(201, complete.replacingOccurrences(of: "new-file", with: "../invalid")),
            reply(308, "", ["Range": "bytes=0-99"]), reply(308, "", ["Range": "bytes=7-9"]),
            reply(404)
        ] {
            let transfer = DriveTransfer { [self] request in
                if request.httpMethod == "POST" { return reply(200, "", ["Location": session]) }
                return response
            }
            do {
                _ = try await transfer.upload(movie: movie, name: movieName, folderID: folder) { XCTAssertLessThan($0, 1) }
                XCTFail("Accepted an invalid response")
            } catch {}
        }
    }

    func testCancellationStopsBeforeAnotherChunk() async {
        let task = Task {
            var calls = 0
            let transfer = DriveTransfer { [self] _ in
                calls += 1
                if calls == 1 { return reply(200, "", ["Location": session]) }
                XCTAssertEqual(calls, 2)
                withUnsafeCurrentTask { $0?.cancel() }
                return reply(308, "", ["Range": "bytes=0-1"])
            }
            return try await transfer.upload(movie: movie, name: movieName, folderID: folder) { _ in }
        }
        do { _ = try await task.value; XCTFail("Cancelled transfer succeeded") }
        catch is CancellationError {}
        catch { XCTFail("Unexpected error \(error)") }
    }
}
