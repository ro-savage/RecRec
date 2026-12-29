import Foundation
import RecCore

@main struct Command {
    static let help = """
    RecRec • work with an ordinary project directory
      recrec-cli new DIR [TITLE]
      recrec-cli add DIR MOVIE [MOVIE ...]
      recrec-cli validate DIR
      recrec-cli inspect DIR
      recrec-cli captions DIR [srt|txt]
      recrec-cli render DIR OUT.{mp4,mov,webm} [--height 720|1080|1440|2160]
                        [--quality compact|balanced|high] [--no-captions]
    Edit DIR/project.json to change trims, order, audio, captions, camera or zooms.
    """

    static func main() async {
        do { try await run(Array(CommandLine.arguments.dropFirst())) }
        catch {
            FileHandle.standardError.write(Data("RecRec: \(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }

    static func run(_ args: [String]) async throws {
        if args.isEmpty || ["help","--help","-h"].contains(args[0]) { print(help); return }
        guard args.count >= 2 else { throw RecError(help) }
        let dir = URL(fileURLWithPath: args[1], isDirectory: true).standardizedFileURL
        if args[0] == "new" {
            guard args.count <= 3 else { throw RecError(help) }
            guard !FileManager.default.fileExists(atPath: dir.appendingPathComponent(Project.fileName).path) else {
                throw RecError("That directory already contains a project.")
            }
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try Project(title: args.count == 3 ? args[2] : dir.lastPathComponent).save(in: dir)
            if let binary = Bundle.main.executableURL {
                let folder = binary.deletingLastPathComponent()
                let guide = folder.lastPathComponent == "MacOS"
                    ? folder.deletingLastPathComponent().appendingPathComponent("Resources/EDITING.md")
                    : folder.appendingPathComponent("EDITING.md")
                try? FileManager.default.copyItem(at: guide, to: dir.appendingPathComponent("EDITING.md"))
            }
            print(dir.path)
            return
        }
        var project = try Project.read(from: dir)
        switch args[0] {
        case "add" where args.count > 2:
            for arg in args.dropFirst(2) {
                let clip = try await Media.copyMovie(URL(fileURLWithPath: arg), into: dir)
                project.clips.append(clip)
                try project.save(in: dir)
                print("\(clip.id)  \(clip.name)")
            }
        case "validate" where args.count == 2:
            print("Valid • \(project.clips.count) takes • \(project.duration) seconds")
        case "inspect" where args.count == 2:
            print("\(project.title) • \(project.duration) seconds")
            for c in project.clips {
                print("\(c.id)  \(c.name)  \(c.trimStart)–\(c.trimEnd)s  \(c.audio.count) audio • \(c.zooms.count) zooms • \(c.captions.count) captions")
            }
        case "captions" where args.count == 2 || (args.count == 3 && ["srt", "txt"].contains(args[2])):
            print(args.count == 3 && args[2] == "txt" ? project.transcript : project.srt)
        case "render" where args.count >= 3:
            let out = URL(fileURLWithPath: args[2])
            var options = RenderOptions()
            var rest = args.dropFirst(3)
            while let flag = rest.popFirst() {
                switch flag {
                case "--height":
                    guard let value = rest.popFirst(), let height = Int(value) else { throw RecError(help) }
                    options.height = height
                case "--quality":
                    guard let value = rest.popFirst() else { throw RecError(help) }
                    options.quality = value
                case "--no-captions": options.burnCaptions = false
                default: throw RecError(help)
                }
            }
            try await Renderer().render(project, in: dir, to: out, options: options) { progress in
                FileHandle.standardError.write(Data("\rRendering \(Int(progress * 100))%".utf8))
            }
            print("\n\(out.path)")
        default: throw RecError(help)
        }
    }
}
