import Foundation
import RecCore

enum DriveHTTP {
    typealias Send = (URLRequest) async throws -> (Data, HTTPURLResponse)

    // Never forward tokens, resumable URLs or video data to redirects.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    static func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw RecError("No response from Google Drive.") }
        return (data, http)
    }

    static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 512 && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    static func validate(_ response: HTTPURLResponse, data: Data) throws {
        guard !(200...299).contains(response.statusCode) else { return }
        // Do not surface response bodies or session URLs in errors.
        let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let error = body?["error"] as? [String: Any]
        let reason = (error?["errors"] as? [[String: Any]])?.first?["reason"] as? String
        switch (response.statusCode, reason) {
        case (401, _): throw RecError("Sign in to Google Drive again with Change account or folder.")
        case (_, "storageQuotaExceeded"): throw RecError("Your Google Drive storage is full.")
        case (_, "accessNotConfigured"): throw RecError("Enable the Google Drive API for this Google Cloud project and try again.")
        case (429, _), (_, "rateLimitExceeded"), (_, "userRateLimitExceeded"):
            throw RecError("Google Drive received too many requests. Try again in a few minutes.")
        case (403, _): throw RecError("Google Drive denied access. Check your folder permissions and Google Workspace sharing policy.")
        case (404, _): throw RecError("This item is missing or inaccessible. Check the account and folder in Google Drive.")
        default: throw RecError("Google Drive could not complete the request (HTTP \(response.statusCode)).")
        }
    }
}
