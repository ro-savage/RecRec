import XCTest
@testable import RecCore

final class ProjectTests: XCTestCase {
    var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data().write(to: dir.appendingPathComponent("video.mp4"))
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: dir) }
    var take: Clip {
        Clip(name: "Demo", video: "video.mp4", duration: 8.5, trimStart: 1, trimEnd: 6,
             audio: [AudioTrack(file: "video.mp4", name: "Source", silences: [.init(start: 3, end: 4)])],
             zooms: [Zoom(start: 3, end: 5)], captions: [
                Caption(start: 0, end: 0.5, text: "Cut"),
                Caption(start: 0.9, end: 2.12, text: "First"),
                Caption(start: 5.1, end: 8, text: "Last")
             ])
    }
    func testRoundTripAndSplit() throws {
        let project = Project(title: "Project", clips: try take.split(at: 3))
        try project.save(in: dir)
        XCTAssertEqual(try Project.read(from: dir), project)
        XCTAssertEqual(project.duration, 5)
        XCTAssertEqual(project.clips[1].trimStart, 3)
        XCTAssertNotEqual(project.clips[0].id, project.clips[1].id)
        XCTAssertThrowsError(try take.split(at: 6))
    }
    func testTimedSubtitles() throws {
        let project = Project(title: "Two", clips: [take, take])
        XCTAssertEqual(project.transcript, "First\nLast\nFirst\nLast")
        XCTAssertTrue(project.srt.contains("00:00:00,000 --> 00:00:01,120\nFirst"))
        XCTAssertTrue(project.srt.contains("00:00:09,100 --> 00:00:10,000\nLast"))
    }
    func testRectangularCameraClampsLegacyPlacementsAndMoves() throws {
        var clip = take
        clip.camera = CameraOverlay(file: clip.video, x: 0.92, y: 0.13, size: 0.25, moves: [
            CameraMove(time: 2, x: 0.08, y: 0.95)
        ])
        let project = Project(title: "Legacy camera", clips: [clip])
        try project.save(in: dir)
        let opened = try Project.read(from: dir)
        XCTAssertEqual(opened, project, "Opening a project must not rewrite its original camera coordinates")
        var camera = try XCTUnwrap(opened.clips.first?.camera)
        XCTAssertEqual(camera.position(at: 1), .init(time: 0, x: 0.875, y: 0.13))
        XCTAssertEqual(camera.position(at: 2), .init(time: 2, x: 0.125, y: 0.875))
        camera.place(x: 1, y: 0, at: 3)
        XCTAssertEqual(camera.moves?.first, .init(time: 2, x: 0.875, y: 0.125))
        camera.resize(to: 1)
        XCTAssertEqual(camera.x, 0.5)
        XCTAssertEqual(camera.y, 0.5)
        XCTAssertEqual(camera.moves?.first, .init(time: 2, x: 0.5, y: 0.5))
        XCTAssertEqual(camera.position(at: 1), .init(time: 0, x: 0.5, y: 0.5))
        XCTAssertEqual(camera.position(at: 2), .init(time: 2, x: 0.5, y: 0.5))
    }
    func testBadMediaAndInvalidRanges() throws {
        var project = Project(title: "Bad", clips: [take])
        try project.validate(in: dir)
        for file in ["/video.mp4", "../video.mp4", "none.mp4", ""] {
            project.clips[0].video = file
            XCTAssertThrowsError(try project.validate(in: dir))
        }
        project.clips = [take]
        project.clips[0].trimEnd = 9
        XCTAssertThrowsError(try project.validate(in: dir))
        project.clips = [take]
        project.clips[0].zooms[0].x = -0.2
        XCTAssertThrowsError(try project.validate(in: dir))
    }
}
