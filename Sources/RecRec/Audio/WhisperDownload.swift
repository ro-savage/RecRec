import CryptoKit
import Foundation
import RecCore

/// A model is never visible to the recognizer until the entire download
/// matches the published file size and digest. Install only the requested one.
struct WhisperDownload: Sendable {
    let fileName: String
    let bytes: Int64
    let sha256: String

    static func model(for locale: Locale) -> Self {
        if locale.language.languageCode?.identifier == "en" {
            return Self(fileName: "ggml-base.en.bin", bytes: 147_964_211,
                        sha256: "a03779c86df3323075f5e796cb2ce5029f00ec8869eee3fdfb897afe36c6d002")
        }
        return Self(fileName: "ggml-base.bin", bytes: 147_951_465,
                    sha256: "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe")
    }

    var url: URL {
        let revision = "5359861c739e955e79d9a303bcbc70fb988958b1"
        return URL(string: "https://huggingface.co/ggerganov/whisper.cpp/resolve/\(revision)/")!
            .appendingPathComponent(fileName)
    }

    func install(in directory: URL, session: URLSession, progress: @escaping @Sendable (Double) -> Void) async throws {
        try Task.checkCancellation()
        let files = FileManager.default
        let destination = directory.appendingPathComponent(fileName)
        if files.fileExists(atPath: destination.path) {
            try verify(destination)
            progress(1)
            return
        }
        progress(0)
        let transfer = Transfer(bytes: bytes, progress: progress)
        let (temporary, response): (URL, URLResponse)
        do {
            (temporary, response) = try await session.download(from: url, delegate: transfer)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw RecError("Whisper download failed. \(error.localizedDescription)")
        }
        defer { try? files.removeItem(at: temporary) }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.url?.scheme == "https", http.statusCode == 200 else {
            let status = (response as? HTTPURLResponse)?.statusCode
            throw RecError("Whisper download failed\(status.map { " (HTTP \($0))" } ?? ""). Please retry.")
        }
        try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        // Stage on the destination volume. moveItem refuses to replace an
        // existing file, even if another download finishes while we verify.
        let staged = directory.appendingPathComponent(".whisper-\(UUID().uuidString).part")
        try files.moveItem(at: temporary, to: staged)
        defer { try? files.removeItem(at: staged) }
        try verify(staged)
        try Task.checkCancellation()
        try files.moveItem(at: staged, to: destination)
        progress(1)
    }

    func verify(_ file: URL) throws {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        guard size == bytes else { throw RecError("The Whisper file size is incorrect. Please retry the download.") }
        try handle.seek(toOffset: 0)
        var digest = SHA256()
        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
            try Task.checkCancellation()
            digest.update(data: chunk)
        }
        let fingerprint = digest.finalize().map { String(format: "%02x", $0) }.joined()
        guard fingerprint == sha256 else {
            throw RecError("Whisper model verification failed. Please retry the download.")
        }
    }

    private final class Transfer: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        // Session calls didCreateTask synchronously before resuming its one task.
        private var observation: NSKeyValueObservation?
        let bytes: Int64
        let progress: @Sendable (Double) -> Void

        init(bytes: Int64, progress: @escaping @Sendable (Double) -> Void) {
            self.bytes = bytes
            self.progress = progress
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(request.url?.scheme == "https" ? request : nil)
        }

        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            observation = task.observe(\.countOfBytesReceived, options: [.old, .new]) { [bytes, progress] task, change in
                guard let total = change.newValue, total > 0 else { return }
                guard total <= bytes else { task.cancel(); return }
                if total * 100 / bytes > (change.oldValue ?? 0) * 100 / bytes {
                    progress(min(0.99, Double(total) / Double(bytes)))
                }
            }
        }
    }
}
