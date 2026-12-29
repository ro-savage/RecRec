import AppKit
import RecCore

enum DriveAction: Identifiable {
    case settings, upload
    var id: Self { self }
}

extension Studio {
    func openDrive(_ action: DriveAction) {
        guard !locked, !exportShown else { return }
        if action == .upload {
            guard mode == .edit, directory != nil, !project.clips.isEmpty else { return }
        }
        player.pause()
        driveSheet = action
    }
}

/// A snapshot of the visible edit. There is deliberately no upload-by-path entry point.
struct DriveMovie {
    let project: Project
    let directory: URL
    let captions: Bool

    var name: String {
        let title = project.title.replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        return (title.isEmpty ? "RecRec" : title) + ".mp4"
    }
}

struct DriveStorage {
    var read: () async throws -> DriveConnection?
    var write: (DriveConnection?) async throws -> Void

    static let keychain = Self(read: {
        guard let data = try DriveKeychain.load() else { return nil }
        return try JSONDecoder().decode(DriveConnection.self, from: data)
    }, write: { account in
        if let account { try DriveKeychain.save(JSONEncoder().encode(account)) }
        else { try DriveKeychain.clear() }
    })
}

@MainActor final class DriveModel: ObservableObject {
    enum Stage: String {
        case loading = "Checking Keychain…"
        case connecting = "Sign in and select a folder in your browser…"
        case saving = "Updating Keychain…"
        case checking = "Checking folder access…"
        case rendering = "Rendering video"
        case uploading = "Uploading to Google Drive"
        case sharing = "Verifying viewer access…"

        var canCancel: Bool { self != .sharing && self != .saving && self != .loading }
    }

    @Published private(set) var stage: Stage?
    @Published private(set) var fraction = 0.0
    @Published private(set) var connection: DriveConnection?
    @Published private(set) var candidate: DriveConnection?
    @Published private(set) var bundled: DriveClient?
    @Published private(set) var client: DriveClient?
    @Published private(set) var uploadedID: String?
    @Published private(set) var link: URL?
    @Published private(set) var cancelling = false
    @Published private(set) var problem: String?
    private(set) var job: Task<Void, Never>?
    private(set) var movie: DriveMovie?
    private let storage: DriveStorage
    private let bundledClient: () throws -> DriveClient?
    private let authorize: (DriveClient) async throws -> DriveConnection
    private let api: (DriveConnection) -> DriveAPI
    private var opened = false

    init(storage: DriveStorage = .keychain,
         bundledClient: @escaping () throws -> DriveClient? = DriveClient.included,
         authorize: @escaping (DriveClient) async throws -> DriveConnection = DriveConnection.connect,
         api: @escaping (DriveConnection) -> DriveAPI = {
        let session = DriveSession(client: $0.client, refreshToken: $0.refreshToken)
        return DriveAPI(send: session.send)
    }) {
        self.storage = storage
        self.bundledClient = bundledClient
        self.authorize = authorize
        self.api = api
    }

    /// Only an explicit Upload in the editor supplies a movie. Reading settings never contacts Google.
    func open(_ movie: DriveMovie?) {
        guard !opened else { return }
        opened = true
        self.movie = movie
        run(.loading) { [self] in
            connection = try await storage.read()
            bundled = try bundledClient()
            if let movie, let connection { try await publish(movie, to: connection) }
        }
    }

    func importClient(_ url: URL) {
        do {
            guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? Int.max < 65_536 else {
                throw RecError("Choose the small Desktop client JSON download from Google Cloud.")
            }
            client = try DriveClient.read(Data(contentsOf: url))
            problem = nil
        } catch { problem = error.localizedDescription }
    }

    func connect() {
        guard let client = client ?? connection?.client ?? bundled else { return }
        run(.connecting) { [self] in
            defer { NSApp.activate(ignoringOtherApps: true) }
            let selected = try await authorize(client)
            try Task.checkCancellation()
            candidate = selected
        }
    }

    func accept() {
        guard let candidate else { return }
        run(.saving) { [self] in
            try await storage.write(candidate)
            connection = candidate
            self.candidate = nil
            client = nil
            if let movie { try await publish(movie, to: candidate) }
        }
    }

    func disconnect() {
        run(.saving) { [self] in
            try await storage.write(nil)
            connection = nil
            client = nil
            candidate = nil
        }
    }

    func retryUpload() {
        guard let connection, let movie, uploadedID == nil else { return }
        run(.checking) { [self] in try await publish(movie, to: connection) }
    }

    func retrySharing() {
        guard let connection, let uploadedID, link == nil else { return }
        run(.sharing) { [self] in
            link = try await api(connection).share(movieID: uploadedID, folderID: connection.folderID)
        }
    }

    func cancel() {
        guard stage?.canCancel == true else { return }
        cancelling = true
        job?.cancel()
    }

    private func run(_ first: Stage, _ operation: @escaping @MainActor () async throws -> Void) {
        guard job == nil else { return }
        stage = first
        problem = nil
        job = Task {
            defer { stage = nil; job = nil; cancelling = false }
            do {
                try await operation()
            } catch {
                if Task.isCancelled || error is CancellationError {
                    if stage == .uploading {
                        problem = "Upload cancelled. If the last bytes arrived, a copy may be in the folder. Check Drive before retrying."
                    }
                } else if error is URLError {
                    problem = "Could not reach Google Drive. Check your connection and try again."
                } else {
                    problem = error.localizedDescription
                }
            }
        }
    }

    private func progress(_ expected: Stage) -> (Double) -> Void {
        stage = expected
        fraction = 0
        return { [weak self] value in
            Task { @MainActor in
                guard let self, self.stage == expected else { return }
                self.fraction = max(self.fraction, value)
            }
        }
    }

    private func checkDestination(_ connection: DriveConnection, with drive: DriveAPI) async throws {
        stage = .checking
        let name = try await drive.folderName(connection.folderID)
        guard name == connection.folderName else {
            throw RecError("The destination has been renamed. Choose the folder again before uploading.")
        }
        try Task.checkCancellation()
    }

    private func publish(_ movie: DriveMovie, to connection: DriveConnection) async throws {
        let drive = api(connection)
        let folder = connection.folderID
        try await checkDestination(connection, with: drive)
        let start = ContinuousClock.now
        let files = FileManager.default
        let scratch = files.temporaryDirectory.appendingPathComponent("RecRec-\(UUID())", isDirectory: true)
        try files.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: scratch) }
        let output = scratch.appendingPathComponent("video.mp4")
        try await Renderer().render(movie.project, in: movie.directory, to: output,
                                    options: .init(burnCaptions: movie.captions), progress: progress(.rendering))
        try Task.checkCancellation()
        // Folder visibility may have changed during a long export.
        if start.duration(to: .now) > .seconds(30) {
            try await checkDestination(connection, with: drive)
        }
        let id = try await DriveTransfer(send: drive.send).upload(movie: output, name: movie.name, folderID: folder,
                                                                progress: progress(.uploading))
        uploadedID = id
        try Task.checkCancellation()
        stage = .sharing
        link = try await drive.share(movieID: id, folderID: folder)
    }
}
