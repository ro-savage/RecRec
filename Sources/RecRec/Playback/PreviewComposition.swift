import AVFoundation
import RecCore

extension CMTime {
    init(previewSeconds: Double) {
        self.init(seconds: previewSeconds, preferredTimescale: 60_000)
    }
}

/// Keep the original screen clock throughout playback. Only the player's
/// playback bounds change when a take is trimmed or split.
@MainActor
enum PreviewComposition {
    static func item(for clip: Clip, in directory: URL) async throws -> AVPlayerItem {
        let composition = AVMutableComposition()
        let screen = AVURLAsset(url: directory.appendingPathComponent(clip.video))
        guard let source = try await screen.loadTracks(withMediaType: .video).first,
              let video = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw RecError("Cannot preview the video in \(clip.name).") }

        let range = try await source.load(.timeRange)
        try video.insertTimeRange(range, of: source, at: .zero)
        video.preferredTransform = try await source.load(.preferredTransform)

        var inputs: [AVAudioMixInputParameters] = []
        for audio in clip.audio where !audio.muted && audio.volume > 0 && audio.offset < clip.trimEnd {
            try Task.checkCancellation()
            let asset = audio.file == clip.video ? screen : AVURLAsset(url: directory.appendingPathComponent(audio.file))
            guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
                throw RecError("No playable audio in \(audio.file).")
            }
            let available = try await track.load(.timeRange)
            let skip = max(0, -audio.offset)
            let delay = max(0, audio.offset)
            let length = min(available.duration.seconds - skip, range.duration.seconds - delay)
            guard length > 0 else { continue }

            guard let destination = composition.addMutableTrack(
                withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid
            ) else { throw RecError("Cannot add \(audio.name) to the preview.") }

            let slice = CMTimeRange(
                start: available.start + CMTime(previewSeconds: skip),
                duration: CMTime(previewSeconds: length)
            )
            try destination.insertTimeRange(slice, of: track, at: CMTime(previewSeconds: delay))
            inputs.append(mix(for: audio, on: destination, duration: clip.duration))
        }

        let item = AVPlayerItem(asset: composition)
        if !inputs.isEmpty {
            let mix = AVMutableAudioMix()
            mix.inputParameters = inputs
            item.audioMix = mix
        }
        item.forwardPlaybackEndTime = CMTime(previewSeconds: clip.trimEnd)
        return item
    }

    private static func mix(for track: AudioTrack, on destination: AVAssetTrack, duration: Double) -> AVAudioMixInputParameters {
        let parameters = AVMutableAudioMixInputParameters(track: destination)
        let volume = Float(track.volume)
        // AVFoundation interpolates between isolated setVolume calls.
        // Explicit constant ramps keep punch-ins completely silent.
        var cursor = CMTime.zero
        func hold(_ value: Float, until seconds: Double) {
            let end = CMTime(previewSeconds: seconds)
            guard end > cursor else { return }
            parameters.setVolumeRamp(fromStartVolume: value, toEndVolume: value,
                                     timeRange: CMTimeRange(start: cursor, end: end))
            cursor = end
        }
        for span in track.silences.sorted(by: { $0.start < $1.start }) {
            hold(volume, until: span.start)
            hold(0, until: span.end)
        }
        hold(volume, until: duration)
        return parameters
    }
}
