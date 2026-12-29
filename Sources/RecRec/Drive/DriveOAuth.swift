import CryptoKit
import Foundation
import RecCore
import Security

struct DriveClient: Codable, Equatable {
    let id: String
    let secret: String

    /// Available only in a build explicitly configured by its publisher.
    static func included() throws -> Self? {
        guard let url = Bundle.main.url(forResource: "DriveClient", withExtension: "json") else { return nil }
        return try read(Data(contentsOf: url))
    }

    static func read(_ data: Data) throws -> Self {
        struct Desktop: Decodable {
            struct Credentials: Decodable { let client_id: String, client_secret: String }
            let installed: Credentials
        }
        guard let values = try? JSONDecoder().decode(Desktop.self, from: data).installed,
              values.client_id.hasSuffix(".apps.googleusercontent.com"),
              DriveHTTP.validID(String(values.client_id.dropLast(".apps.googleusercontent.com".count))),
              !values.client_secret.isEmpty else {
            throw RecError("Choose a Google OAuth client JSON file for a Desktop app.")
        }
        // Only the client details come from the file. Endpoints are fixed.
        return Self(id: values.client_id, secret: values.client_secret)
    }
}

struct DriveOAuth {
    static let scope = "https://www.googleapis.com/auth/drive.file"
    let state: String
    let verifier: String

    init() throws {
        func nonce() throws -> String {
            var bytes = [UInt8](repeating: 0, count: 32)
            guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
                throw RecError("Could not start a secure Google sign-in.")
            }
            return Self.base64URL(Data(bytes))
        }
        state = try nonce()
        verifier = try nonce()
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    func url(client: DriveClient, redirect: URL) -> URL {
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        let fields = [
            "client_id": client.id, "redirect_uri": redirect.absoluteString, "response_type": "code",
            "state": state, "code_challenge": challenge, "code_challenge_method": "S256",
            "scope": Self.scope, "access_type": "offline", "prompt": "consent",
            "trigger_onepick": "true", "allow_folder_selection": "true",
            "mimetypes": "application/vnd.google-apps.folder"
        ]
        url.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        return url.url!
    }

    struct Token: Decodable {
        let access_token: String
        let refresh_token: String?
        let expires_in: Int
        let scope: String?
    }

    static func token(client: DriveClient, fields: [String: String], send: DriveHTTP.Send) async throws -> Token {
        var params = fields
        params["client_id"] = client.id
        params["client_secret"] = client.secret
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        let form = params.map { $0.key + "=" + ($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "") }
        request.httpBody = Data(form.joined(separator: "&").utf8)
        let (data, response) = try await send(request)
        if response.statusCode == 400 || response.statusCode == 401 {
            throw RecError("Google rejected this sign-in. Check the Desktop client and reconnect your account.")
        }
        try DriveHTTP.validate(response, data: data)
        guard let token = try? JSONDecoder().decode(Token.self, from: data),
              !token.access_token.isEmpty, token.scope == nil || token.scope == scope else {
            throw RecError("Google did not grant the requested Drive access. Try connecting again.")
        }
        return token
    }

    func exchange(client: DriveClient, code: String, redirect: URL,
                  send: DriveHTTP.Send = DriveHTTP.send) async throws -> Token {
        let token = try await Self.token(client: client, fields: [
            "grant_type": "authorization_code", "code": code, "code_verifier": verifier,
            "redirect_uri": redirect.absoluteString
        ], send: send)
        guard token.refresh_token?.isEmpty == false else {
            throw RecError("Google did not grant offline access. Reconnect and approve access to the folder.")
        }
        return token
    }
}

/// One connection per operation. Short-lived access tokens stay in memory.
actor DriveSession {
    private let client: DriveClient
    private let refreshToken: String
    private let transport: DriveHTTP.Send
    private var accessToken: String?
    private var expires: Date

    init(client: DriveClient, refreshToken: String, initial: DriveOAuth.Token? = nil,
         transport: @escaping DriveHTTP.Send = DriveHTTP.send) {
        self.client = client
        self.refreshToken = refreshToken
        self.transport = transport
        accessToken = initial?.access_token
        expires = Date().addingTimeInterval(Double(initial?.expires_in ?? 0))
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url, url.scheme == "https", url.host == "www.googleapis.com",
              url.user == nil, url.password == nil, url.port == nil,
              url.path.hasPrefix("/drive/v3/") || url.path.hasPrefix("/upload/drive/v3/") else {
            throw RecError("Unexpected Google Drive destination.")
        }
        var authorized = request
        for attempt in 0...1 {
            try Task.checkCancellation()
            if accessToken == nil || expires.timeIntervalSinceNow < 60 {
                let token = try await DriveOAuth.token(client: client, fields: [
                    "grant_type": "refresh_token", "refresh_token": refreshToken
                ], send: transport)
                accessToken = token.access_token
                expires = Date().addingTimeInterval(Double(token.expires_in))
            }
            authorized.setValue("Bearer " + (accessToken ?? ""), forHTTPHeaderField: "Authorization")
            let reply = try await transport(authorized)
            if reply.1.statusCode != 401 || attempt == 1 { return reply }
            accessToken = nil
        }
        throw RecError("Sign in to Google Drive again.")
    }
}
