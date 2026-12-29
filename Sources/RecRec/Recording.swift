import AppKit
import AVFoundation
import RecCore

extension Studio {
    func refreshDevices() {
        devices = CaptureEngine.devices(.audio)
        cameras = CaptureEngine.devices(.video)
        if !devices.contains(where: { $0.uniqueID == micID }) { micID = "" }
        if !cameras.contains(where: { $0.uniqueID == cameraID }) { cameraID = "" }
    }

    func clearSource() {
        sourcePicker?.close()
        sourcePicker = nil
        currentSource = nil
        isPicking = false
        sourceProblem = nil
    }

    func pickSource() {
        guard mode == .setup, !locked else { return }
        clearSource()
        isPicking = true
        let picker = SourcePicker(window: windowMode) { [weak self] result in
            guard let self, self.isPicking else { return }
            self.isPicking = false
            switch result {
            case .success(let source?):
                self.beginCountdown(for: source)
            case .success(nil):
                self.clearSource()
            case .failure(let error):
                self.clearSource()
                self.restoreWindow()
                self.sourceProblem = "Could not select a source. " + error.localizedDescription
            }
        }
        sourcePicker = picker
        picker.present()
    }

    func beginCountdown(for source: CaptureSource) {
        guard mode == .setup, !locked else { return }
        currentSource = source
        let timer = RecordingCountdown(preparing: camera)
        countdown = timer
        floating.showCountdown(studio: self, source: source, timer: timer)
        mainWindow?.orderOut(nil)
        guard camera else {
            armCountdown(timer)
            return
        }

        let deviceID = cameraID.isEmpty ? nil : cameraID
        previewTask = Task {
            do {
                let preview = try await capture.startPreview(cameraID: deviceID)
                guard countdown === timer, !Task.isCancelled else { return }
                previewTask = nil
                floating.showCountdown(studio: self, source: source, timer: timer, preview: preview)
                armCountdown(timer)
            } catch {
                guard countdown === timer, !Task.isCancelled else { return }
                stopTake()
                message = error.localizedDescription
            }
        }
    }

    private func armCountdown(_ timer: RecordingCountdown) {
        timer.start { [weak self, weak timer] in
            guard let self, let timer, self.countdown === timer else { return }
            self.floating.hideCountdown()
            self.countdown = nil
            self.startTake()
        }
    }

    private func startTake() {
        guard let source = currentSource, !locked else { return }
        busy = "Starting recording…"
        stopReason = nil
        let settings = CaptureRequest(source: source, microphone: microphone, systemAudio: system, camera: camera,
                                      cursor: cursor, clicks: cursor && clicks,
                                      microphoneID: micID.isEmpty ? nil : micID)
        Task {
            defer { busy = nil }
            do {
                let directory = try ensureDirectory()
                takePath = "takes/" + UUID().uuidString
                let folder = directory.appendingPathComponent(takePath)
                try await capture.start(settings, in: folder) {
                    mainWindow?.orderOut(nil)
                }
                started = Date()
                mode = .recording
                floating.show(studio: self, source: source.frame, preview: capture.cameraPreview)
            } catch {
                _ = floating.close()
                await capture.stopPreview()
                clearSource()
                restoreWindow()
                message = error.localizedDescription
            }
        }
    }

    func restoreWindow() {
        NSApp.activate(ignoringOtherApps: true)
        mainWindow?.makeKeyAndOrderFront(nil)
    }

    func stopTake() {
        if let countdown {
            countdown.cancel()
            let opening = previewTask
            opening?.cancel()
            previewTask = nil
            if opening != nil || capture.cameraPreview != nil {
                // A permission request or a blocking camera startup can finish
                // after Stop. Drain it before allowing another take to start.
                busy = "Closing camera…"
                Task {
                    await opening?.value
                    await capture.stopPreview()
                    busy = nil
                }
            }
            self.countdown = nil
            _ = floating.close()
            clearSource()
            restoreWindow()
            return
        }
        guard mode == .recording, let directory, busy == nil else { return }
        busy = "Saving recording…"
        let placement = floating.close()
        Task {
            do {
                let seconds = try await capture.stop()
                restoreWindow()
                let prefix = takePath + "/"
                let issues = capture.warnings
                func available(_ name: String) -> Bool {
                    FileManager.default.fileExists(atPath: directory.appendingPathComponent(prefix + name).path)
                        && !issues.contains { $0.hasPrefix(name + " unavailable") }
                }
                var clip = Clip(name: "Take \(project.clips.count + 1)", video: prefix + "screen.mp4", duration: seconds)
                if available("camera.mp4") {
                    var overlay = placement ?? CameraOverlay(file: "camera.mp4")
                    overlay.file = prefix + "camera.mp4"
                    overlay.moves = overlay.moves?.filter { $0.time < seconds }
                    clip.camera = overlay
                }
                if available("mic.m4a") { clip.audio.append(AudioTrack(file: prefix + "mic.m4a", name: "Microphone")) }
                if available("system.m4a") { clip.audio.append(AudioTrack(file: prefix + "system.m4a", name: "System audio")) }
                var warnings = capture.warnings
                if let stopReason { warnings.append(stopReason) }
                finishTake(clip, warnings: warnings)
            } catch {
                busy = nil
                clearSource()
                restoreWindow()
                mode = project.clips.isEmpty ? .setup : .edit
                message = "\(error.localizedDescription)\nRecording folder: \(directory.appendingPathComponent(takePath).path)"
            }
        }
    }

    /// Save the completed media references before spending time on recognition.
    /// A missing or cancelled transcript must never cost the user the take.
    func finishTake(_ clip: Clip, warnings: [String]) {
        add([clip])
        busy = nil
        if !warnings.isEmpty {
            message = ([message].compactMap { $0 } + warnings).joined(separator: "\n")
        }
        if automaticallyTranscribe, !needsSave,
           let track = Self.transcriptionSource(in: clip, preferSystem: useSystemTranscript) {
            transcribe(track, automatic: true)
        }
    }

    func startVoice() {
        guard !locked, let directory, let clip else { return }
        player.pause()
        if player.time >= clip.trimEnd - 0.1 { player.seek(clip.trimStart) }
        voiceStart = player.time
        stopReason = nil
        busy = "Opening microphone…"
        // Monitor the backing tracks without playing the old narration into the mic.
        if let index = clip.audio.firstIndex(where: { $0.id == replacing }) {
            var monitor = clip
            monitor.audio[index].muted = true
            player.load(monitor, in: directory)
        }
        Task {
            defer { busy = nil }
            do {
                try FileManager.default.createDirectory(at: directory.appendingPathComponent("voiceovers"), withIntermediateDirectories: true)
                takePath = "voiceovers/\(UUID().uuidString).m4a"
                try await voice.start(url: directory.appendingPathComponent(takePath), microphoneID: micID.isEmpty ? nil : micID)
                started = Date()
                mode = .dubbing
                player.play()
            } catch {
                player.load(clip, in: directory)
                message = error.localizedDescription
            }
        }
    }

    func stopVoice() {
        guard mode == .dubbing, busy == nil else { return }
        busy = "Saving voiceover…"
        player.pause()
        Task {
            defer { busy = nil; mode = .edit }
            do {
                let seconds = try await voice.stop()
                let number = (clip?.audio.filter { $0.file.hasPrefix("voiceovers/") }.count ?? 0) + 1
                let track = AudioTrack(file: takePath, name: "Voiceover \(number)", offset: voiceStart)
                let end = min(clip?.trimEnd ?? .infinity, voiceStart + seconds)
                edit { clip in
                    if end > voiceStart, let i = clip.audio.firstIndex(where: { $0.id == replacing }) {
                        clip.audio[i].silences.append(TimeSpan(start: voiceStart, end: end))
                    }
                    clip.audio.append(track)
                }
                replacing = track.id
                player.seek(voiceStart)
                if let stopReason { message = stopReason }
            } catch {
                if let clip, let directory { player.load(clip, in: directory) }
                message = error.localizedDescription
            }
        }
    }

    static func clamp(_ captions: [Caption], to duration: Double, offset: Double = 0) -> [Caption] {
        captions.compactMap { cue in
            var value = cue
            value.start = max(0, cue.start + offset)
            value.end = min(duration, cue.end + offset)
            return value.end > value.start ? value : nil
        }
    }

    static func transcriptionSource(in clip: Clip, preferSystem: Bool) -> AudioTrack? {
        let preferred = preferSystem ? "system.m4a" : "mic.m4a"
        return clip.audio.first { $0.file.hasSuffix("/" + preferred) } ?? clip.audio.first
    }

    func checkSelectedModel() async {
        let engine = speechEngine, language = locale
        modelState = nil
        let state: ModelState
        do { state = try await recognizer.status(of: engine, locale: language) }
        catch { state = .unavailable(error.localizedDescription) }
        guard !Task.isCancelled, language == locale, engine == speechEngine else { return }
        modelState = state
    }

    func transcribe(_ track: AudioTrack, automatic: Bool = false) {
        guard mode == .edit, !locked, let directory, let clip else { return }
        player.pause()
        let url = directory.appendingPathComponent(track.file)
        let language = locale
        let engine = speechEngine
        busy = "Preparing transcription…"
        transcriptionTask = Task {
            defer { busy = nil; transcriptionTask = nil }
            do {
                try Task.checkCancellation()
                var used = engine
                let cues = try await recognizer.run(url, locale: language, engine: engine) { selectedEngine in
                    used = selectedEngine
                    busy = "Transcribing \(track.name) with \(selectedEngine.rawValue)…"
                }
                try Task.checkCancellation()
                let valid = Self.clamp(cues, to: clip.duration, offset: track.offset)
                guard !valid.isEmpty else {
                    if !automatic { throw RecError("No speech found in this track.") }
                    return
                }
                guard selected == clip.id else { return }
                edit { $0.captions = valid }
                showCaptions = true
                lastRecognizer = used
                save()
            } catch is CancellationError {
                // The finished take and any existing captions are already safe.
            } catch {
                let prefix = automatic ? "The take was saved. " : ""
                message = [message, prefix + "Could not transcribe \(track.name). " + error.localizedDescription]
                    .compactMap { $0 }.joined(separator: "\n")
            }
        }
    }
}
