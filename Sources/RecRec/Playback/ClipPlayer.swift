import AVFoundation
import Combine
import RecCore

@MainActor
final class ClipPlayer: ObservableObject {
    @Published private(set) var time: Double = 0
    @Published private(set) var playing = false
    @Published private(set) var error: String?
    var onEnd: (() -> Void)?

    let screen = AVPlayer()
    let camera = AVPlayer()

    private var clipID: UUID?
    private var bounds = 0.0...0.0
    private var loadTask: Task<Void, Never>?
    private var seekTask: Task<Void, Never>?
    private var ready = false
    private var statuses: [NSKeyValueObservation] = []
    private var notifications: [NSObjectProtocol] = []
    private var clock: Any?

    init() {
        // Both players start against a shared host clock. The audio belongs to
        // the screen composition, even when the camera is hidden or dragged.
        screen.automaticallyWaitsToMinimizeStalling = false
        camera.automaticallyWaitsToMinimizeStalling = false
        camera.isMuted = true
        clock = screen.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) {
            [weak self] _ in
            MainActor.assumeIsolated { self?.updateTime() }
        }
    }

    deinit {
        loadTask?.cancel()
        seekTask?.cancel()
        if let clock { screen.removeTimeObserver(clock) }
        for token in notifications { NotificationCenter.default.removeObserver(token) }
    }

    func load(_ clip: Clip, in directory: URL) {
        let sameClip = clipID == clip.id
        reset(keepFrame: sameClip)
        clipID = clip.id
        bounds = clip.trimStart...clip.trimEnd
        time = sameClip ? clamped(time) : clip.trimStart
        playing = playing && sameClip && time < clip.trimEnd
        loadTask = Task { [weak self] in
            do {
                // Coalesce repeated slider edits before reopening source files.
                if sameClip { try await Task.sleep(for: .milliseconds(45)) }
                let screen = try await PreviewComposition.item(for: clip, in: directory)
                try Task.checkCancellation()
                let camera = clip.camera.map { AVPlayerItem(url: directory.appendingPathComponent($0.file)) }
                self?.install(screen, camera: camera)
            } catch {
                if !Task.isCancelled { self?.fail(error.localizedDescription) }
            }
        }
    }

    func unload() {
        reset(keepFrame: false)
        clipID = nil
        bounds = 0...0
        time = 0
        playing = false
    }

    func play() {
        guard clipID != nil, !playing, error == nil else { return }
        playing = true
        if time >= bounds.upperBound {
            seek(bounds.lowerBound)
        } else if ready && seekTask == nil {
            startPlayback()
        }
    }

    func pause() {
        screen.pause()
        camera.pause()
        updateTime()
        playing = false
    }

    func seek(_ seconds: Double) {
        guard seconds.isFinite else { return }
        time = clamped(seconds)
        guard ready else { return }
        seekTask?.cancel()
        screen.pause()
        camera.pause()

        // An exact seek to the end of a movie may produce a blank frame.
        let target = CMTime(previewSeconds: max(bounds.lowerBound, min(time, bounds.upperBound - 1.0 / 600)))
        let cameraTime = cameraTarget(target)
        seekTask = Task { [weak self, screen, camera] in
            guard !Task.isCancelled else { return }
            async let screenSeek = screen.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
            if let cameraTime {
                _ = await camera.seek(to: cameraTime, toleranceBefore: .zero, toleranceAfter: .zero)
            }
            _ = await screenSeek
            guard !Task.isCancelled, let self else { return }
            self.seekTask = nil
            if self.playing { self.startPlayback() }
        }
    }

    private func clamped(_ seconds: Double) -> Double {
        min(bounds.upperBound, max(bounds.lowerBound, seconds))
    }

    private func cameraTarget(_ target: CMTime) -> CMTime? {
        guard let item = camera.currentItem else { return nil }
        let end = item.duration.seconds
        guard end.isFinite else { return target }
        return min(target, CMTime(previewSeconds: max(0, end - 1.0 / 600)))
    }

    private func startPlayback() {
        let host = CMClockGetTime(CMClockGetHostTimeClock()) + CMTime(previewSeconds: 0.04)
        let target = CMTime(previewSeconds: time)
        screen.setRate(1, time: target, atHostTime: host)
        if let cameraTime = cameraTarget(target), cameraTime == target {
            camera.setRate(1, time: target, atHostTime: host)
        }
    }

    private func updateTime() {
        guard ready, playing, seekTask == nil else { return }
        let position = screen.currentTime().seconds
        if position.isFinite { time = clamped(position) }
    }

    private func install(_ movie: AVPlayerItem, camera lens: AVPlayerItem?) {
        loadTask = nil
        screen.replaceCurrentItem(with: movie)
        camera.replaceCurrentItem(with: lens)
        for item in [movie, lens].compactMap({ $0 }) {
            let observer = item.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.checkStatus() }
            }
            statuses.append(observer)
        }
        let center = NotificationCenter.default
        notifications.append(center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                                  object: movie, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.ready, self.playing, self.seekTask == nil,
                      self.screen.currentItem === movie else { return }
                self.pause()
                self.time = self.bounds.upperBound
                self.onEnd?()
            }
        })
        notifications.append(center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification,
                                                  object: movie, queue: .main) { [weak self] notice in
            MainActor.assumeIsolated {
                guard let self, self.screen.currentItem === movie else { return }
                let cause = notice.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                self.fail(cause?.localizedDescription ?? "Playback stopped unexpectedly.")
            }
        })
    }

    private func checkStatus() {
        guard loadTask == nil, let movie = screen.currentItem else { return }
        let items = [movie, camera.currentItem].compactMap { $0 }
        if let failed = items.first(where: { $0.status == .failed }) {
            fail(failed.error?.localizedDescription ?? "This video cannot be played.")
        } else if !ready, items.allSatisfy({ $0.status == .readyToPlay }) {
            ready = true
            seek(time)
        }
    }

    private func fail(_ message: String) {
        reset(keepFrame: false)
        playing = false
        error = message
    }

    private func reset(keepFrame: Bool) {
        ready = false
        error = nil
        loadTask?.cancel()
        loadTask = nil
        seekTask?.cancel()
        seekTask = nil
        statuses.removeAll()
        for token in notifications { NotificationCenter.default.removeObserver(token) }
        notifications.removeAll()
        for player in [screen, camera] {
            player.pause()
            player.currentItem?.cancelPendingSeeks()
            if !keepFrame { player.replaceCurrentItem(with: nil) }
        }
    }
}
