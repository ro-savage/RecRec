import XCTest
@testable import RecCore

final class RenderTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        try XCTSkipUnless(Renderer.executable(named: "ffmpeg") != nil && Renderer.executable(named: "ffprobe") != nil,
                          "Install FFmpeg and ffprobe for the media integration tests.")
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("RecRec tests ' \(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let dir { try FileManager.default.removeItem(at: dir) }
    }

    @discardableResult
    private func run(_ args: [String], program: String = "ffmpeg") throws -> Data {
        let process = Process(), output = Pipe()
        process.executableURL = try XCTUnwrap(Renderer.executable(named: program))
        process.arguments = ["-v", "error"] + args
        process.currentDirectoryURL = dir
        process.standardOutput = output
        try process.run()
        let result = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return result
    }

    private func screen() throws -> Clip {
        try run(["-f", "lavfi", "-i", "color=red:s=320x180:r=30:d=3,drawbox=x=160:y=0:w=160:h=180:color=blue:t=fill",
                 "-f", "lavfi", "-i", "sine=frequency=440:duration=3", "-c:v", "libx264", "-c:a", "aac", "demo.mp4"])
        return Clip(name: "Test", video: "demo.mp4", duration: 3, trimStart: 0.5, trimEnd: 2.5)
    }

    private func verify(_ file: String, video: String, audio: String, duration: Double) throws {
        let probe = try run(["-show_entries", "format=duration:stream=codec_name,width,height,nb_frames", "-of", "json", file], program: "ffprobe")
        let info = try XCTUnwrap(JSONSerialization.jsonObject(with: probe) as? [String: Any])
        let streams = try XCTUnwrap(info["streams"] as? [[String: Any]])
        XCTAssertEqual(streams.compactMap { $0["codec_name"] as? String }, [video, audio])
        XCTAssertEqual(streams.first?["width"] as? Int, 1280)
        XCTAssertEqual(streams.first?["height"] as? Int, 720)
        if video != "vp9" {
            let count = try XCTUnwrap(streams.first?["nb_frames"] as? String)
            XCTAssertEqual(Int(count), Int((duration * 30).rounded()))
        }
        let format = try XCTUnwrap(info["format"] as? [String: Any])
        let seconds = try XCTUnwrap(format["duration"] as? String)
        XCTAssertEqual(try XCTUnwrap(Double(seconds)), duration, accuracy: 0.05)
    }

    private func frame(_ file: String, at time: Double) throws -> [UInt8] {
        let bytes = try run(["-ss", String(time), "-i", file, "-frames:v", "1", "-vf", "scale=320:180",
                             "-pix_fmt", "rgb24", "-f", "rawvideo", "pipe:1"])
        guard bytes.count == 320 * 180 * 3 else { throw RecError("Missing frame at \(time) seconds.") }
        return Array(bytes)
    }

    func testTimelinePictureAndSound() async throws {
        var first = try screen()
        try run(["-f", "lavfi", "-i", "color=lime:s=240x180:r=24:d=3", "-c:v", "libx264", "camera clip.mp4"])
        first.camera = CameraOverlay(file: "camera clip.mp4", x: 0.25, y: 0.5, size: 0.5)
        first.zooms = [Zoom(start: 1.4, end: 2.2, x: 0.75)]
        first.captions = [Caption(start: 1.4, end: 2.1, text: "Visible: '100%' — RecRec 👋")]
        first.audio = [
            AudioTrack(file: "demo.mp4", name: "Late", offset: 1, silences: [.init(start: 1.5, end: 3)]),
            AudioTrack(file: "demo.mp4", name: "Quiet", volume: 0.25, offset: -0.5, silences: [.init(start: 0, end: 2)]),
            AudioTrack(file: "demo.mp4", name: "Muted", muted: true)
        ]
        let second = Clip(name: "Silent", video: "camera clip.mp4", duration: 3, trimEnd: 0.5)
        let project = Project(title: "Test", clips: [first, second])
        let output = dir.appendingPathComponent("finished.mp4")
        var progress: [Double] = []
        try await Renderer().render(project, in: dir, to: output, options: .init(height: 720)) { progress.append($0) }
        XCTAssertEqual(progress, progress.sorted())
        XCTAssertEqual(progress.last, 1)
        try verify("finished.mp4", video: "h264", audio: "aac", duration: 2.5)
        let before = try frame("finished.mp4", at: 0.3)
        let during = try frame("finished.mp4", at: 1.2)
        let after = try frame("finished.mp4", at: 2.3)
        let center = (90 * 320 + 80) * 3, corner = (30 * 320 + 40) * 3
        XCTAssertGreaterThan(before[center + 1], 200, "Camera center must be green")
        for (x, y) in [(4, 49), (155, 49), (4, 130), (155, 130)] {
            XCTAssertGreaterThan(before[(y * 320 + x) * 3 + 1], 200, "Camera should cover all four corners of a 160×90 rectangle")
        }
        XCTAssertGreaterThan(before[corner], 200, "Screen above the camera must remain red")
        XCTAssertGreaterThan(during[corner + 2], 200, "Zoom to right must make left corner blue")
        XCTAssertGreaterThan(during[center + 1], 200, "Camera must stay fixed during zoom")
        XCTAssertGreaterThan(after[corner + 1], 200, "Second take must be green")
        func whitePixels(_ frame: [UInt8]) -> Int {
            stride(from: 140 * 320 * 3, to: frame.count, by: 3).filter {
                frame[$0] > 160 && frame[$0 + 1] > 160 && frame[$0 + 2] > 160
            }.count
        }
        XCTAssertLessThan(whitePixels(before), 2)
        XCTAssertGreaterThan(whitePixels(during), 20)
        XCTAssertLessThan(whitePixels(after), 2)

        let samples = try run(["-i", "finished.mp4", "-vn", "-ar", "16000", "-ac", "1", "-f", "f32le", "pipe:1"])
            .withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        func peak(_ quarter: Int) -> Float {
            let start = 4000 + 8000 * quarter
            return samples.dropFirst(start).prefix(1600).map(abs).max() ?? -1
        }
        XCTAssertLessThan(peak(0), 0.002, "Delayed track must start silent")
        XCTAssertGreaterThan(peak(1), 0.06)
        XCTAssertLessThan(peak(2), 0.002, "Silenced region must mute the original audio")
        XCTAssertEqual(peak(3) / peak(1), 0.25, accuracy: 0.03)
        XCTAssertLessThan(peak(4), 0.002, "Second take has no audio")
    }

    func testCameraAspectFillAndEdgeClamping() async throws {
        var clip = try screen()
        clip.trimEnd = 1.3
        // A 4:3 source has red bands above and below the central 16:9 region.
        // Center cropping must remove both bands while preserving the green corners.
        try run(["-f", "lavfi", "-i", "color=red:s=320x240:r=30:d=2,drawbox=x=0:y=30:w=320:h=180:color=lime:t=fill",
                 "-c:v", "libx264", "camera.mp4"])
        clip.camera = CameraOverlay(file: "camera.mp4", x: 0, y: 0, size: 0.5,
                                    moves: [CameraMove(time: 0.9, x: 1, y: 1)])
        let project = Project(title: "Camera framing", clips: [clip])
        try await Renderer().render(project, in: dir, to: dir.appendingPathComponent("framing.mp4"), options: .init(height: 720))
        let before = try frame("framing.mp4", at: 0.2)
        let after = try frame("framing.mp4", at: 0.6)
        for (x, y) in [(4, 4), (155, 4), (4, 85), (155, 85)] {
            let left = (y * 320 + x) * 3 + 1
            let right = ((y + 90) * 320 + x + 160) * 3 + 1
            XCTAssertGreaterThan(before[left], 200)
            XCTAssertLessThan(before[right], 30)
            XCTAssertLessThan(after[left], 30)
            XCTAssertGreaterThan(after[right], 200)
        }
    }

    func testCameraMovesAcrossACut() async throws {
        var clip = try screen()
        try run(["-f", "lavfi", "-i", "color=lime:s=240x180:r=24:d=3", "-c:v", "libx264", "camera.mp4"])
        clip.camera = CameraOverlay(file: "camera.mp4", x: 0.25, y: 0.25, size: 0.25, moves: [
            CameraMove(time: 0.5, x: 0.75, y: 0.75),
            CameraMove(time: 1.1, x: 0.25, y: 0.75),
            CameraMove(time: 1.43, x: 0.75, y: 0.25),
            CameraMove(time: 2.35, x: 0.25, y: 0.25)
        ])
        clip.trimStart = 0
        var cuts = try clip.split(at: 0.4)
        cuts[1].trimStart = 0.8
        cuts[1].trimEnd = 2.1
        let project = Project(title: "Camera moves", clips: cuts)
        try await Renderer().render(project, in: dir, to: dir.appendingPathComponent("moves.mp4"), options: .init(height: 720))
        let frames = try run(["-i", "moves.mp4", "-vf", "scale=160:90", "-pix_fmt", "rgb24", "-f", "rawvideo", "pipe:1"])
        let bytes = 160 * 90 * 3
        XCTAssertEqual(frames.count, 51 * bytes)
        // Green uniquely identifies the camera. Check all four positions on every
        // frame, including the cut, an exact frame boundary and a fractional move.
        let centers = [(40, 22), (120, 67), (40, 67), (120, 22)]
        for n in 0..<(frames.count / bytes) {
            let visible = centers.indices.filter { i in
                let (x, y) = centers[i]
                return frames[n * bytes + (y * 160 + x) * 3 + 1] > 200
            }
            let expected = n < 12 ? 0 : n < 21 ? 1 : n < 31 ? 2 : 3
            XCTAssertEqual(visible, [expected], "Incorrect camera position at output frame \(n)")
        }
    }

    func testAdditionalCodecsAndReplacement() async throws {
        var clip = try screen()
        clip.trimEnd = 0.9
        let project = Project(title: "Formats", clips: [clip])
        for (ext, video, audio, quality) in [("mov", "hevc", "aac", "compact"), ("webm", "vp9", "opus", "high")] {
            let output = dir.appendingPathComponent("output.\(ext)")
            try Data("Old file".utf8).write(to: output)
            try await Renderer().render(project, in: dir, to: output,
                                        options: .init(height: 720, quality: quality, burnCaptions: false))
            try verify(output.lastPathComponent, video: video, audio: audio, duration: 0.4)
        }
    }

    func testStaticScreenSeekAndSourceProtection() async throws {
        // ScreenCaptureKit may deliver no changed pixels for several seconds.
        // Place two frames nine seconds apart and cut in the middle of the gap.
        try run(["-f", "lavfi", "-i", "color=red:s=320x240:r=1:d=1",
                 "-f", "lavfi", "-i", "color=blue:s=320x240:r=1:d=1",
                 "-filter_complex", "[0:v][1:v]concat=n=2:v=1:a=0,setpts=N*9/TB[v]",
                 "-map", "[v]", "-c:v", "libx264", "-fps_mode", "vfr", "static.mp4"])
        let clip = Clip(name: "Static", video: "static.mp4", duration: 10, trimStart: 8.4, trimEnd: 9.6,
                        captions: [Caption(start: 9.1, end: 10, text: "Trim this caption at the last frame.")])
        let project = Project(title: "Sparse recording", clips: [clip])
        let source = dir.appendingPathComponent(clip.video)
        let renderer = Renderer(), options = RenderOptions(height: 720)
        let original = try Data(contentsOf: source)
        do {
            try await renderer.render(project, in: dir, to: source, options: options)
            XCTFail("Must not replace an original recording")
        } catch let error as RecError {
            XCTAssertTrue(error.localizedDescription.contains("overwrite"))
        }
        XCTAssertEqual(try Data(contentsOf: source), original)
        try await renderer.render(project, in: dir, to: dir.appendingPathComponent("cut.mp4"), options: options)
        try verify("cut.mp4", video: "h264", audio: "aac", duration: 1.2)
        let center = 3 * (90 * 320 + 160)
        let red = try frame("cut.mp4", at: 0.2)
        let blue = try frame("cut.mp4", at: 0.9)
        XCTAssertGreaterThan(red[center], 200)
        XCTAssertLessThan(red[3 * (90 * 320 + 10)], 10, "Aspect fit preserves black bars")
        XCTAssertGreaterThan(blue[center + 2], 200)
    }

    func testCancelledRenderPreservesDestination() async throws {
        let project = Project(title: "Cancellation", clips: [try screen()])
        let renderer = Renderer(), output = dir.appendingPathComponent("existing.mp4")
        let original = Data("Original".utf8)
        try original.write(to: output)
        do {
            try await renderer.render(project, in: dir, to: output, options: .init(height: 720)) { _ in renderer.cancel() }
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
        XCTAssertEqual(try Data(contentsOf: output), original)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: dir.path).contains { $0.hasPrefix(".recrec-") })
    }
}
