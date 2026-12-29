import XCTest
import CryptoKit
@testable import RecRec

final class DriveOAuthTests: XCTestCase {
    private let client = DriveClient(id: "123-test.apps.googleusercontent.com", secret: "test+&=")

    func testDesktopJSONOnly() throws {
        let json = #"{"installed":{"client_id":"123-test.apps.googleusercontent.com","client_secret":"test+&=","token_uri":"https://invalid.example/"}}"#
        XCTAssertEqual(try DriveClient.read(Data(json.utf8)), client)
        for invalid in [json.replacingOccurrences(of: "installed", with: "web"),
                        json.replacingOccurrences(of: "googleusercontent.com", with: "invalid.example"), "{}"] {
            XCTAssertThrowsError(try DriveClient.read(Data(invalid.utf8)))
        }
    }

    func testPickerRequestsOneFolderWithLimitedScopeAndPKCE() throws {
        let request = try DriveOAuth()
        let redirect = URL(string: "http://127.0.0.1:45678/")!
        let url = request.url(client: client, redirect: redirect)
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(url.host, "accounts.google.com")
        XCTAssertEqual(query["scope"], "https://www.googleapis.com/auth/drive.file")
        XCTAssertEqual(query["redirect_uri"], redirect.absoluteString)
        XCTAssertEqual(query["client_id"], client.id)
        XCTAssertEqual(query["state"], request.state)
        XCTAssertEqual(query["prompt"], "consent")
        XCTAssertEqual(query["access_type"], "offline")
        XCTAssertEqual(query["trigger_onepick"], "true")
        XCTAssertEqual(query["allow_folder_selection"], "true")
        XCTAssertEqual(query["mimetypes"], "application/vnd.google-apps.folder")
        XCTAssertNil(query["client_secret"])
        XCTAssertNil(query["code_verifier"])
        XCTAssertEqual(query["code_challenge_method"], "S256")
        XCTAssertGreaterThanOrEqual(request.verifier.count, 43)
        let expected = Data(SHA256.hash(data: Data(request.verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        XCTAssertEqual(query["code_challenge"], expected)
        XCTAssertNotEqual(request.state, try DriveOAuth().state)
        XCTAssertNotEqual(request.state, request.verifier)
    }

    func testCodeExchangeUsesExactRedirectAndNeedsRefreshTokenAndLimitedScope() async throws {
        let flow = try DriveOAuth()
        let redirect = URL(string: "http://127.0.0.1:47628/")!
        let accepted = #"{"access_token":"test","expires_in":3600,"refresh_token":"refresh","scope":"https://www.googleapis.com/auth/drive.file"}"#
        let token = try await flow.exchange(client: client, code: "code+&", redirect: redirect) { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.absoluteString, "https://oauth2.googleapis.com/token")
            let form = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            XCTAssertTrue(form.contains("code_verifier=" + flow.verifier))
            XCTAssertTrue(form.contains("code=code%2B%26"))
            XCTAssertTrue(form.contains("redirect_uri=http%3A%2F%2F127.0.0.1%3A47628%2F"))
            return self.reply(request, 200, accepted)
        }
        XCTAssertEqual(token.refresh_token, "refresh")
        for response in [accepted.replacingOccurrences(of: "drive.file", with: "drive"),
                         accepted.replacingOccurrences(of: "refresh_token", with: "missing")] {
            do {
                _ = try await flow.exchange(client: client, code: "test", redirect: redirect) { request in
                    self.reply(request, 200, response)
                }
                XCTFail("Unexpected grant accepted")
            } catch {}
        }
    }

    func testRefreshOnUnauthorizedAndRejectUnsafeHosts() async throws {
        var tokens = 0, calls = 0
        let session = DriveSession(client: client, refreshToken: "test token") { request in
            if request.url?.host == "oauth2.googleapis.com" {
                XCTAssertEqual(request.url?.path, "/token")
                let form = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
                XCTAssertTrue(form.contains("client_secret=test%2B%26%3D"))
                XCTAssertTrue(form.contains("refresh_token=test%20token"))
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                tokens += 1
                return self.reply(request, 200, #"{"access_token":"token\#(tokens)","expires_in":3600}"#)
            }
            calls += 1
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer token\(tokens)")
            return self.reply(request, calls == 1 ? 401 : 200, "{}")
        }
        for url in ["https://www.googleapis.com.evil.invalid/", "http://www.googleapis.com/drive/v3/files", "https://www.googleapis.com:444/"] {
            do { _ = try await session.send(URLRequest(url: URL(string: url)!)); XCTFail("Unexpected host") } catch {}
        }
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(tokens, 0)
        let request = URLRequest(url: URL(string: "https://www.googleapis.com/drive/v3/files")!)
        _ = try await session.send(request)
        _ = try await session.send(request)
        XCTAssertEqual(tokens, 2)
        XCTAssertEqual(calls, 3)
    }

    private func reply(_ request: URLRequest, _ status: Int, _ body: String) -> (Data, HTTPURLResponse) {
        (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}
