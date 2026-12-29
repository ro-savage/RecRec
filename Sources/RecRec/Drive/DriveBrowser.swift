import AppKit
import Network
import RecCore

/// One browser sign-in and Google Picker selection. The callback URL is also
/// needed when exchanging the authorization code, including its ephemeral port.
@MainActor enum DriveBrowser {
    typealias Reply = (code: String, folderID: String, redirect: URL)

    static func authorize(state: String, makeURL: @escaping (URL) -> URL) async throws -> Reply {
        try await authorize(state: state, timeout: .seconds(300), open: { NSWorkspace.shared.open($0) }, makeURL: makeURL)
    }

    static func authorize(state: String, timeout: Duration, open: @escaping (URL) -> Bool,
                          makeURL: @escaping (URL) -> URL) async throws -> Reply {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        parameters.requiredInterfaceType = .loopback
        let listener = try NWListener(using: parameters)
        let callback = Callback(state: state)
        listener.newConnectionHandler = { connection in
            Task { @MainActor in callback.accept(connection) }
        }
        listener.stateUpdateHandler = { [weak listener] status in
            Task { @MainActor in
                guard callback.pending != nil else { return }
                switch status {
                case .ready:
                    guard callback.redirect == nil else { return }
                    guard let port = listener?.port,
                          let redirect = URL(string: "http://127.0.0.1:\(port.rawValue)/") else {
                        return callback.finish(.failure(RecError("Could not start Google sign-in on this Mac.")))
                    }
                    callback.redirect = redirect
                    if !open(makeURL(redirect)) {
                        callback.finish(.failure(RecError("Could not open your browser for Google sign-in.")))
                    }
                case .failed(let error): callback.finish(.failure(error))
                default: break
                }
            }
        }
        let timer = Task {
            try await Task.sleep(for: timeout)
            callback.finish(.failure(RecError("Google sign-in timed out. Connect again to retry.")))
        }
        defer {
            timer.cancel()
            listener.cancel()
            callback.connections.forEach { $0.cancel() }
        }
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                callback.pending = continuation
                listener.start(queue: .main)
            }
        } onCancel: {
            Task { @MainActor in callback.finish(.failure(CancellationError())) }
        }
    }

    @MainActor private final class Callback {
        let state: String
        var redirect: URL?
        var pending: CheckedContinuation<Reply, Error>?
        var connections = [NWConnection]()

        init(state: String) { self.state = state }

        func finish(_ outcome: Result<Reply, Error>) {
            pending?.resume(with: outcome)
            pending = nil
        }

        func accept(_ connection: NWConnection) {
            guard pending != nil, connections.count < 8 else { return connection.cancel() }
            connections.append(connection)
            connection.start(queue: .main)
            receive(connection, Data())
        }

        func close(_ connection: NWConnection) {
            connections.removeAll { $0 === connection }
            connection.cancel()
        }

        func receive(_ connection: NWConnection, _ partial: Data) {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384 - partial.count) { data, _, done, error in
                Task { @MainActor in
                    guard let data, error == nil, self.pending != nil else { return self.close(connection) }
                    let bytes = partial + data
                    guard let end = bytes.range(of: Data("\r\n\r\n".utf8)) else {
                        if done || bytes.count >= 16_384 { return self.close(connection) }
                        return self.receive(connection, bytes)
                    }
                    let header = String(decoding: bytes[..<end.lowerBound], as: UTF8.self)
                    self.respond(connection, outcome: self.parse(header))
                }
            }
        }

        // A favicon request or an unrelated local visit must not end the user's sign-in.
        func parse(_ header: String) -> Result<Reply, Error>? {
            let lines = header.components(separatedBy: "\r\n")
            let request = lines[0].split(separator: " ")
            guard let redirect, let port = redirect.port, request.count == 3, request[0] == "GET",
                  lines.dropFirst().contains(where: { $0.lowercased() == "host: 127.0.0.1:\(port)" }),
                  request[1].hasPrefix("/?"), let items = URLComponents(string: String(request[1]))?.queryItems else { return nil }
            func value(_ name: String) -> String? {
                let matches = items.filter { $0.name == name }
                return matches.count == 1 ? matches[0].value : nil
            }
            guard !state.isEmpty, value("state") == state else { return nil }
            if items.contains(where: { $0.name == "error" }) {
                if value("error") == "access_denied" { return .failure(CancellationError()) }
                return .failure(RecError("Google could not authorize this connection. Check the OAuth client and try again."))
            }
            guard let code = value("code"), !code.isEmpty,
                  code.utf8.allSatisfy({ (33...126).contains($0) }) else {
                return .failure(RecError("Google did not return a sign-in code. Please reconnect."))
            }
            guard let folder = value("picked_file_ids"), DriveHTTP.validID(folder) else {
                return .failure(RecError("Choose one Google Drive folder. Check that the Google Picker API is enabled."))
            }
            return .success((code, folder, redirect))
        }

        func respond(_ connection: NWConnection, outcome: Result<Reply, Error>?) {
            let status = outcome == nil ? "400 Bad Request" : "200 OK"
            let text = outcome == nil ? "Invalid sign-in request." : "Return to RecRec to continue. You can close this tab."
            let html = "<!doctype html><meta charset=utf-8><title>RecRec</title><h1>RecRec</h1><p>\(text)</p>"
            let response = [
                "HTTP/1.1 \(status)", "Content-Type: text/html; charset=utf-8", "Content-Length: \(html.utf8.count)",
                "Connection: close", "Cache-Control: no-store", "Referrer-Policy: no-referrer",
                "Content-Security-Policy: default-src 'none'; frame-ancestors 'none'", "", html
            ].joined(separator: "\r\n")
            connection.send(content: Data(response.utf8), contentContext: .finalMessage, completion: .contentProcessed { _ in
                Task { @MainActor in
                    self.close(connection)
                    if let outcome { self.finish(outcome) }
                }
            })
        }
    }
}
