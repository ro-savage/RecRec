import Foundation
import RecCore

/// Upload one rendered MP4 in bounded chunks. Authorization and redirects
/// are handled by the caller's transport. Session URLs stay in memory.
struct DriveTransfer {
    let send: DriveHTTP.Send

    private struct UploadedFile: Decodable {
        let id: String
        let parents: [String]
        let size: String
    }

    func upload(movie: URL, name: String, folderID: String, progress: @escaping (Double) -> Void) async throws -> String {
        try Task.checkCancellation()
        guard DriveHTTP.validID(folderID) else { throw RecError("Choose a Google Drive folder.") }
        let file = try FileHandle(forReadingFrom: movie)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        guard size > 0 else { throw RecError("The exported movie is empty.") }
        progress(0)
        let session = try await start(name: name, folderID: folderID, size: size)
        var offset: UInt64 = 0
        var sent: UInt64 = 0
        var queryStatus = false
        var retries = 0
        while true {
            try Task.checkCancellation()
            var request = URLRequest(url: session)
            request.httpMethod = "PUT"
            if queryStatus {
                // A lost reply can mean even the last chunk arrived. Ask
                // Drive before re-sending any bytes or starting another file.
                request.setValue("bytes */\(size)", forHTTPHeaderField: "Content-Range")
                request.httpBody = Data()
            } else {
                let count = Int(min(size - offset, 4 * 1_048_576)) // 256 KiB multiple except the final chunk
                try file.seek(toOffset: offset)
                guard let bytes = try file.read(upToCount: count), bytes.count == count else {
                    throw RecError("The exported movie changed during upload.")
                }
                sent = offset + UInt64(count)
                request.setValue("video/mp4", forHTTPHeaderField: "Content-Type")
                request.setValue("bytes \(offset)-\(sent - 1)/\(size)", forHTTPHeaderField: "Content-Range")
                request.httpBody = bytes
            }
            request.setValue(String(request.httpBody?.count ?? 0), forHTTPHeaderField: "Content-Length")
            guard let (data, response) = try await transmit(request) else {
                try await backoff(retries)
                retries += 1
                queryStatus = true
                continue
            }
            if response.statusCode == 308 {
                let next = try acknowledgedBytes(response, sent: sent)
                guard next >= offset, next < size else { throw RecError("Drive reported inconsistent upload progress.") }
                if next > offset {
                    retries = 0
                    offset = next
                    progress(Double(offset) / Double(size))
                } else if !queryStatus {
                    try await backoff(retries)
                    retries += 1
                }
                queryStatus = false
                continue
            }
            if response.statusCode == 404 {
                throw RecError("The Drive upload session expired. Check the destination before retrying.")
            }
            try DriveHTTP.validate(response, data: data)
            guard [200, 201].contains(response.statusCode), sent == size,
                  let uploaded = try? JSONDecoder().decode(UploadedFile.self, from: data),
                  DriveHTTP.validID(uploaded.id), uploaded.id != folderID,
                  uploaded.parents == [folderID], uploaded.size == String(size) else {
                throw RecError("Drive did not confirm the file and folder. Check Drive before uploading again.")
            }
            progress(1)
            return uploaded.id
        }
    }

    private func start(name: String, folderID: String, size: UInt64) async throws -> URL {
        let endpoint = "https://www.googleapis.com/upload/drive/v3/files?uploadType=resumable"
            + "&supportsAllDrives=true&ignoreDefaultVisibility=true&fields=id,parents,size"
        var request = URLRequest(url: URL(string: endpoint)!)
        request.httpMethod = "POST"
        request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("video/mp4", forHTTPHeaderField: "X-Upload-Content-Type")
        request.setValue(String(size), forHTTPHeaderField: "X-Upload-Content-Length")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "name": name, "parents": [folderID], "mimeType": "video/mp4"
        ])
        var retries = 0
        while true {
            guard let (data, response) = try await transmit(request) else {
                try await backoff(retries)
                retries += 1
                continue
            }
            try DriveHTTP.validate(response, data: data)
            guard response.statusCode == 200, let location = response.value(forHTTPHeaderField: "Location"),
                  let url = URL(string: location, encodingInvalidCharacters: false),
                  let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
                  parts.scheme == "https", parts.host == "www.googleapis.com",
                  parts.user == nil, parts.password == nil, parts.fragment == nil,
                  parts.port == nil, parts.percentEncodedPath == "/upload/drive/v3/files",
                  parts.queryItems?.contains(where: { $0.name == "upload_id" && $0.value?.isEmpty == false }) == true
            else { throw RecError("Drive returned an invalid upload address.") }
            return url
        }
    }

    private func acknowledgedBytes(_ response: HTTPURLResponse, sent: UInt64) throws -> UInt64 {
        guard let range = response.value(forHTTPHeaderField: "Range") else { return 0 }
        let prefix = "bytes=0-"
        guard range.hasPrefix(prefix), let end = UInt64(range.dropFirst(prefix.count)), end < sent else {
            throw RecError("Drive returned an invalid upload range.")
        }
        return end + 1
    }

    /// Only temporary failures return nil. Authorization and policy failures
    /// must reach the UI without repeatedly sending the movie.
    private func transmit(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)? {
        try Task.checkCancellation()
        do {
            let result = try await send(request)
            try Task.checkCancellation()
            switch result.1.statusCode {
            case 408, 429, 500...599: return nil
            default: return result
            }
        } catch let error as URLError {
            if Task.isCancelled || error.code == .cancelled { throw CancellationError() }
            switch error.code {
            case .networkConnectionLost, .timedOut, .cannotConnectToHost, .notConnectedToInternet: return nil
            default: throw error
            }
        }
    }

    private func backoff(_ retries: Int) async throws {
        guard retries < 3 else { throw RecError("Drive stopped responding. Check the destination before retrying.") }
        try await Task.sleep(for: .milliseconds(500 << retries))
    }
}
