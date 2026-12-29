import XCTest
import RecCore
@testable import RecRec

@MainActor final class DriveModelTests: XCTestCase {
    private let connection = DriveConnection(client: .init(id: "test", secret: "test"),
        refreshToken: "demo", account: "demo@example.invalid", folderID: "dest", folderName: "Demos")

    func testTeamBuildUsesItsOwnClientAndRequiresConfirmationBeforeSaving() async throws {
        let team = connection
        var saves = [DriveConnection?]()
        var requests = 0
        let model = DriveModel(storage: .init(read: { nil }, write: { saves.append($0) }),
                               bundledClient: { team.client }, authorize: { selected in
            XCTAssertEqual(selected, team.client)
            requests += 1
            return team
        })
        model.open(nil)
        await model.job?.value
        XCTAssertEqual(requests, 0)
        XCTAssertEqual(model.bundled, team.client)
        model.connect()
        await model.job?.value
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(model.candidate, team)
        XCTAssertTrue(saves.isEmpty)
        model.accept()
        await model.job?.value
        XCTAssertEqual(saves, [team])
        model.disconnect()
        await model.job?.value
        XCTAssertEqual(saves, [team, nil])
        XCTAssertNil(model.connection)
        XCTAssertEqual(model.bundled, team.client)
    }

    func testSavedClientWinsOverReleaseClientOnReconnect() async {
        let account = connection
        let model = DriveModel(storage: .init(read: { account }, write: { _ in XCTFail() }),
                               bundledClient: { DriveClient(id: "another", secret: "fixture") },
                               authorize: { client in
            XCTAssertEqual(client, account.client)
            throw CancellationError()
        })
        model.open(nil)
        await model.job?.value
        model.connect()
        await model.job?.value
        XCTAssertEqual(model.connection, account)
        XCTAssertNil(model.candidate)
        XCTAssertNil(model.problem)
    }

    func testUploadIsAnExplicitEditorActionAndLocksTheWorkspace() {
        let studio = Studio()
        studio.openDrive(.upload)
        XCTAssertNil(studio.driveSheet)
        studio.openDrive(.settings)
        XCTAssertEqual(studio.driveSheet, .settings)
        XCTAssertTrue(studio.locked)
        studio.driveSheet = nil
        studio.mode = .edit
        studio.openDrive(.upload)
        XCTAssertNil(studio.driveSheet)
        studio.directory = FileManager.default.temporaryDirectory
        studio.project = Project(title: "Test", clips: [.init(name: "Test", video: "a.mp4", duration: 1)])
        studio.openDrive(.upload)
        XCTAssertEqual(studio.driveSheet, .upload)
        XCTAssertTrue(studio.locked)
        studio.driveSheet = nil
        XCTAssertFalse(studio.locked)
    }

    func testSetupAndMissingConnectionNeverPublish() async throws {
        let account = connection
        let model = DriveModel(storage: .init(read: { account }, write: { _ in XCTFail() }),
                               api: { _ in XCTFail("Settings made a network request"); return DriveAPI { _ in throw CancellationError() } })
        model.open(nil)
        await model.job?.value
        XCTAssertEqual(model.connection, connection)
        let fresh = DriveModel(storage: .init(read: { nil }, write: { _ in XCTFail() }),
                               api: { _ in XCTFail("Missing connection"); return DriveAPI { _ in throw CancellationError() } })
        fresh.open(.init(project: Project(title: "Sample"), directory: FileManager.default.temporaryDirectory, captions: false))
        await fresh.job?.value
        XCTAssertNil(fresh.connection)
        XCTAssertNil(fresh.problem)
    }

    func testRenderAndRetrySharingWithoutDuplicateUpload() async throws {
        guard let ffmpeg = Renderer.executable(named: "ffmpeg") else { throw XCTSkip("Needs FFmpeg") }
        let files = FileManager.default, dir = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: dir) }
        let source = dir.appendingPathComponent("input.mp4")
        let task = Process()
        task.executableURL = ffmpeg
        task.arguments = ["-v","error","-f","lavfi","-i","color=red:s=160x90:d=1","-c:v","libx264",source.path]
        try task.run()
        task.waitUntilExit()
        XCTAssertEqual(task.terminationStatus, 0)
        let original = try Data(contentsOf: source)
        let clip = Clip(name: "Take", video: "input.mp4", duration: 1, trimEnd: 0.4)
        let project = Project(title: "Example / Video", clips: [clip])
        let account = connection
        var uploads = 0, grants = 0
        let api = DriveAPI { request in
            let url = try XCTUnwrap(request.url)
            var status = 200, body = "", headers = [String: String]()
            switch (url.path, request.httpMethod) {
            case ("/drive/v3/files/dest", "GET"):
                body = #"{"id":"dest","name":"Demos","mimeType":"application/vnd.google-apps.folder","trashed":false,"capabilities":{"canAddChildren":true}}"#
            case ("/upload/drive/v3/files", "POST"):
                let json = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
                XCTAssertEqual(json?["name"] as? String, "Example - Video.mp4")
                XCTAssertEqual(json?["parents"] as? [String], ["dest"])
                headers["Location"] = "https://www.googleapis.com/upload/drive/v3/files?upload_id=test"
            case ("/upload/drive/v3/files", "PUT"):
                uploads += 1
                let movie = try XCTUnwrap(request.httpBody)
                XCTAssertNotEqual(movie, original)
                XCTAssertEqual(String(decoding: movie[4..<8], as: UTF8.self), "ftyp")
                body = #"{"id":"new","parents":["dest"],"size":"\#(movie.count)"}"#
            case ("/drive/v3/files/new", "GET"):
                body = #"{"id":"new","parents":["dest"],"trashed":false,"mimeType":"video/mp4","webViewLink":"https://drive.google.com/file/d/new/view"}"#
            case ("/drive/v3/files/new/permissions", "POST"):
                grants += 1
                if grants == 1 { status = 403 }
                body = "{}"
            case ("/drive/v3/files/new/permissions", "GET"), ("/drive/v3/files/dest/permissions", "GET"):
                body = grants < 2 ? #"{"permissions":[]}"# : #"{"permissions":[{"type":"anyone","role":"reader","allowFileDiscovery":false}]}"#
            default: XCTFail("Unexpected request")
            }
            return (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!)
        }
        let model = DriveModel(storage: .init(read: { account }, write: { _ in XCTFail() }), api: { _ in api })
        model.open(.init(project: project, directory: dir, captions: false))
        await model.job?.value
        XCTAssertEqual(model.uploadedID, "new")
        XCTAssertNotNil(model.problem)
        XCTAssertNil(model.link)
        model.retrySharing()
        await model.job?.value
        XCTAssertEqual(model.link?.absoluteString, "https://drive.google.com/file/d/new/view")
        XCTAssertNil(model.problem)
        XCTAssertEqual(uploads, 1)
        XCTAssertEqual(grants, 2)
        XCTAssertEqual(try files.contentsOfDirectory(atPath: dir.path), ["input.mp4"])
        XCTAssertEqual(try Data(contentsOf: source), original)
    }
}
