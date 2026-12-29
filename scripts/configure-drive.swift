// Run by build.sh only for a publisher-configured build. Installed app credentials
// can be recovered by recipients. Never use a web/server client or a user token.
import Foundation

struct Desktop: Codable {
    struct Client: Codable {
        let client_id: String
        let client_secret: String
    }
    let installed: Client
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let files = FileManager.default
guard CommandLine.arguments.count == 2,
      let input = ProcessInfo.processInfo.environment["RECREC_GOOGLE_CLIENT_FILE"],
      input.hasPrefix("/") else {
    fail("Set RECREC_GOOGLE_CLIENT_FILE to an absolute file path outside the repository.")
}
let root = URL(fileURLWithPath: files.currentDirectoryPath).resolvingSymlinksInPath()
let source = URL(fileURLWithPath: input).standardizedFileURL.resolvingSymlinksInPath()
let resources = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL.resolvingSymlinksInPath()
guard !source.path.hasPrefix(root.path + "/"),
      resources.path.hasPrefix(root.path + "/.build/packaging."),
      resources.path.hasSuffix("/RecRec.app/Contents/Resources") else {
    fail("Keep the Google client outside the checkout and use the app packaging script.")
}

guard let properties = try? source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
      properties.isRegularFile == true, let size = properties.fileSize, size < 65_536,
      let bytes = try? Data(contentsOf: source),
      let desktop = try? JSONDecoder().decode(Desktop.self, from: bytes),
      desktop.installed.client_id.wholeMatch(of: #/[0-9]+-[a-zA-Z0-9_-]+\.apps\.googleusercontent\.com/#) != nil,
      desktop.installed.client_secret.wholeMatch(of: #/[a-zA-Z0-9_-]{12,128}/#) != nil else {
    fail("Expected a Google Desktop OAuth client JSON file. No credentials were printed.")
}

// Encoding typed fields drops unused project metadata and any other keys in the input.
let destination = resources.appendingPathComponent("DriveClient.json")
do {
    try JSONEncoder().encode(desktop).write(to: destination, options: .withoutOverwriting)
} catch {
    fail("Could not configure Google Drive in the staged app.")
}
print("Google Drive configured for this build. Keep configured app bundles out of Git.")
