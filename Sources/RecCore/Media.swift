import AVFoundation
import Foundation

public enum Media {
    /// Keep imported media portable and independent of the source file's lifetime.
    public static func copyMovie(_ source: URL, into directory: URL) async throws -> Clip {
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration).seconds
        guard duration.isFinite, duration > 0, try await asset.load(.isPlayable),
              try await !asset.loadTracks(withMediaType: .video).isEmpty else {
            throw RecError("Cannot play \(source.lastPathComponent). Try an H.264 or HEVC movie with a .mov or .mp4 extension.")
        }
        let hasAudio = try await !asset.loadTracks(withMediaType: .audio).isEmpty
        let path = try copy(source, into: directory)
        return Clip(name: source.deletingPathExtension().lastPathComponent, video: path, duration: duration,
                    audio: hasAudio ? [AudioTrack(file: path, name: "Original audio")] : [])
    }

    public static func copyAudio(_ source: URL, into directory: URL, at offset: Double) async throws -> AudioTrack {
        let asset = AVURLAsset(url: source)
        guard try await asset.load(.isPlayable), try await !asset.loadTracks(withMediaType: .audio).isEmpty else {
            throw RecError("Choose a playable audio file.")
        }
        return AudioTrack(file: try copy(source, into: directory), name: source.deletingPathExtension().lastPathComponent, offset: offset)
    }

    private static func copy(_ url: URL, into directory: URL) throws -> String {
        let folder = "media/\(UUID().uuidString)"
        try FileManager.default.createDirectory(at: directory.appendingPathComponent(folder), withIntermediateDirectories: true)
        let path = folder + "/" + url.lastPathComponent
        try FileManager.default.copyItem(at: url.resolvingSymlinksInPath(), to: directory.appendingPathComponent(path))
        return path
    }
}
