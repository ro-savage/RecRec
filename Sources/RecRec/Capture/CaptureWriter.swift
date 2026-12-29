import AVFoundation

enum CaptureTrack: String {
    case screen, camera, mic, system
    var isVideo: Bool { self == .screen || self == .camera }
    var filename: String { rawValue + (isVideo ? ".mp4" : ".m4a") }
}

/// Each file has one independent codec and the same session origin. Optional
/// files only appear under their final names once the encoder finalizes them.
final class CaptureWriter {
    private let writer: AVAssetWriter
    private let input: AVAssetWriterInput
    private let destination: URL
    private var lastTime = CMTime.invalid
    private var lastVideoFrame: CMSampleBuffer?
    private var audioFrames: Int64 = 0

    init(directory: URL, track: CaptureTrack, sample: CMSampleBuffer, filename: String? = nil) throws {
        destination = directory.appendingPathComponent(filename ?? track.filename)
        let temporary = directory.appendingPathComponent("recording-\(UUID().uuidString)-\(track.filename)")
        guard let description = sample.formatDescription else { throw CaptureFailure("Missing media format.") }
        let settings: [String: Any]
        if track.isVideo, let pixels = sample.imageBuffer {
            let width = CVPixelBufferGetWidth(pixels)
            let height = CVPixelBufferGetHeight(pixels)
            settings = [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: width,
                AVVideoHeightKey: height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: max(1_000_000, width * height * 5),
                    AVVideoMaxKeyFrameIntervalDurationKey: 2,
                    AVVideoExpectedSourceFrameRateKey: 30,
                    AVVideoAllowFrameReorderingKey: false
                ]
            ]
        } else if !track.isVideo, let format = description.audioStreamBasicDescription {
            let channels = min(2, max(1, Int(format.mChannelsPerFrame)))
            settings = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVNumberOfChannelsKey: channels,
                AVSampleRateKey: 48_000,
                AVEncoderBitRateKey: channels * 96_000
            ]
        } else {
            throw CaptureFailure("Unsupported \(track.rawValue) input format.")
        }

        // Use MPEG-4 timing for AAC too. Apple's .m4a mode inserts an
        // iTunes-specific priming offset when decoded by other players.
        writer = try AVAssetWriter(outputURL: temporary, fileType: .mp4)
        if track.isVideo { writer.movieFragmentInterval = CMTime(value: 10, timescale: 1) }
        input = AVAssetWriterInput(mediaType: track.isVideo ? .video : .audio,
                                   outputSettings: settings, sourceFormatHint: description)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw CaptureFailure("Unsupported encoder settings.") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CaptureFailure("Unable to start encoder.") }
        writer.startSession(atSourceTime: .zero)
    }

    @discardableResult
    func append(_ sample: CMSampleBuffer) throws -> Bool {
        let time = sample.presentationTimeStamp
        guard writer.status == .writing else { throw writer.error ?? CaptureFailure("Encoder stopped.") }
        guard (!lastTime.isValid || time > lastTime), input.isReadyForMoreMediaData else { return false }
        if input.mediaType == .audio {
            guard try fillGap(before: sample) else { return false }
            audioFrames += Int64(sample.numSamples)
        }
        guard input.append(sample) else { throw writer.error ?? CaptureFailure("Could not record sample.") }
        if sample.imageBuffer != nil { lastVideoFrame = sample }
        lastTime = time
        return true
    }

    /// AVAssetWriter's AAC encoder collapses gaps between PCM buffers. Add
    /// real silence if an input starts late or a device drops a packet.
    private func fillGap(before sample: CMSampleBuffer) throws -> Bool {
        guard let description = sample.formatDescription, let format = description.audioStreamBasicDescription,
              format.mSampleRate > 0 else { throw CaptureFailure("Invalid audio format.") }
        let rate = CMTimeScale(format.mSampleRate)
        let position = sample.presentationTimeStamp.convertScale(rate, method: .default).value
        while position - audioFrames > rate / 500 { // tolerate 2 ms of device jitter
            guard input.isReadyForMoreMediaData else { return false }
            let count = Int(min(Int64(rate), position - audioFrames))
            let pcm = AVAudioFormat(cmAudioFormatDescription: description)
            guard let silence = AVAudioPCMBuffer(pcmFormat: pcm, frameCapacity: AVAudioFrameCount(count)) else {
                throw CaptureFailure("Could not allocate audio buffer.")
            }
            silence.frameLength = AVAudioFrameCount(count)
            for buffer in UnsafeMutableAudioBufferListPointer(silence.mutableAudioBufferList) {
                if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
            }
            let timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: rate),
                                             presentationTimeStamp: CMTime(value: audioFrames, timescale: rate),
                                             decodeTimeStamp: .invalid)
            let pad = try CMSampleBuffer(dataBuffer: nil, formatDescription: description, numSamples: count,
                                         sampleTimings: [timing], sampleSizes: [Int(format.mBytesPerFrame)])
            guard CMSampleBufferSetDataBufferFromAudioBufferList(pad, blockBufferAllocator: nil,
                     blockBufferMemoryAllocator: nil, flags: 0, bufferList: silence.audioBufferList) == noErr,
                  CMSampleBufferSetDataReady(pad) == noErr, input.append(pad) else {
                throw writer.error ?? CaptureFailure("Could not synchronize the audio track.")
            }
            audioFrames += Int64(count)
        }
        return input.isReadyForMoreMediaData
    }

    func finish(at end: CMTime) async throws {
        guard writer.status == .writing, lastTime.isValid else {
            let error = writer.error ?? CaptureFailure("No usable samples received.")
            cancel()
            throw error
        }
        // ScreenCaptureKit only emits new frames for changes. Extend the
        // final image through Stop even if the entire take was a still frame.
        let frameInterval = CMTime(value: 1, timescale: 30)
        if let frame = lastVideoFrame, lastTime + frameInterval < end {
            try append(frame.retimed(to: end - frameInterval, duration: frameInterval))
        }
        lastVideoFrame = nil
        writer.endSession(atSourceTime: end)
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? CaptureFailure("Encoder failed to finish.") }
        try FileManager.default.moveItem(at: writer.outputURL, to: destination)
    }

    func cancel() {
        if writer.status == .writing { writer.cancelWriting() }
        lastVideoFrame = nil
    }
}

extension CMSampleBuffer {
    /// Video frames and linear PCM each have a single timing entry covering
    /// the whole buffer. Preserve its per-sample duration.
    func retimed(to time: CMTime, duration: CMTime? = nil) throws -> CMSampleBuffer {
        var timing = try sampleTimingInfo(at: 0)
        if let duration { timing.duration = duration }
        else if imageBuffer != nil, !timing.duration.isNumeric { timing.duration = CMTime(value: 1, timescale: 30) }
        timing.presentationTimeStamp = time
        timing.decodeTimeStamp = .invalid
        return try CMSampleBuffer(copying: self, withNewTiming: [timing])
    }
}
