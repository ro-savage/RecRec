import Foundation
import XCTest
@testable import RecRec

final class DriveBrowserTests: XCTestCase {
    /// Substitute only the browser. Exercise the real listener on the local Mac.
    @MainActor func testOnlyMatchingCallbackCompletesSignIn() async throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let responseReceived = expectation(description: "Browser sees a safe response")
        let result = try await DriveBrowser.authorize(state: "abc", timeout: .seconds(5), open: { redirect in
            XCTAssertEqual(redirect.host, "127.0.0.1")
            XCTAssertEqual(redirect.scheme, "http")
            XCTAssertNotNil(redirect.port)
            XCTAssertEqual(redirect.path, "/")
            Task {
                do {
                    for query in ["favicon.ico", "?code=bogus", "?state=other&code=bogus", "?state=abc&state=other&code=bogus"] {
                        let (_, response) = try await session.data(from: URL(string: redirect.absoluteString + query)!)
                        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 400)
                    }
                    let callback = URL(string: redirect.absoluteString + "?state=abc&code=4%2Fsecret&picked_file_ids=folder_1-2")!
                    let (data, response) = try await session.data(from: callback)
                    XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
                    XCTAssertEqual((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Cache-Control"), "no-store")
                    let page = String(decoding: data, as: UTF8.self)
                    XCTAssertFalse(page.contains("secret"))
                    XCTAssertFalse(page.contains("folder_1"))
                } catch { XCTFail(error.localizedDescription) }
                responseReceived.fulfill()
            }
            return true
        }, makeURL: { $0 })
        await fulfillment(of: [responseReceived], timeout: 2)
        XCTAssertEqual(result.code, "4/secret")
        XCTAssertEqual(result.folderID, "folder_1-2")
        XCTAssertEqual(result.redirect.absoluteString, "http://127.0.0.1:\(try XCTUnwrap(result.redirect.port))/")
    }

    @MainActor func testDenialBadCodeAndBadFolderAreRejected() async throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        for query in ["error=access_denied", "error=sensitive", "code=a", "picked_file_ids=x",
                      "code=a&picked_file_ids=x%2Cy", "code=a&picked_file_ids=x&picked_file_ids=y",
                      "code=a&code=b&picked_file_ids=x", "code=a&picked_file_ids=..%2Ffile"] {
            do {
                _ = try await DriveBrowser.authorize(state: "abc", timeout: .seconds(3), open: { redirect in
                    let callback = URL(string: redirect.absoluteString + "?state=abc&" + query)!
                    Task { _ = try? await session.data(from: callback) }
                    return true
                }, makeURL: { $0 })
                XCTFail("Invalid callback accepted")
            } catch {
                XCTAssertEqual(error is CancellationError, query == "error=access_denied")
                XCTAssertFalse(error.localizedDescription.contains("sensitive"))
                XCTAssertFalse(error.localizedDescription.contains("timed out"))
            }
        }
    }

    @MainActor func testTimeoutAndCancellation() async throws {
        do {
            _ = try await DriveBrowser.authorize(state: "abc", timeout: .milliseconds(75), open: { _ in true }, makeURL: { $0 })
            XCTFail("Sign-in succeeded without a callback")
        } catch { XCTAssertTrue(error.localizedDescription.contains("timed out")) }
        let waiting = expectation(description: "Waiting for browser")
        let signIn = Task {
            try await DriveBrowser.authorize(state: "abc", timeout: .seconds(3), open: { _ in
                waiting.fulfill()
                return true
            }, makeURL: { $0 })
        }
        await fulfillment(of: [waiting], timeout: 2)
        signIn.cancel()
        do { _ = try await signIn.value; XCTFail("Sign-in succeeded after cancellation") }
        catch is CancellationError {}
    }
}
