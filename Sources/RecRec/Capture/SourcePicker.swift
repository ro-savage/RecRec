import AppKit
@preconcurrency import ScreenCaptureKit

/// Keep the exact filter authorized by the system for one take. Rebuilding a
/// filter from a global list or requesting a screenshot can require a second,
/// unrelated grant for the entire desktop.
struct CaptureSource {
    let title: String
    let isWindow: Bool
    let frame: CGRect
    let filter: SCContentFilter

    @MainActor init(filter: SCContentFilter, window: Bool) throws {
        var frame = filter.contentRect
        var name = window ? "Selected window" : "Selected display"
        if #available(macOS 15.2, *) {
            if window, let selected = filter.includedWindows.first {
                frame = selected.frame
                let app = selected.owningApplication?.applicationName ?? "Window"
                let title = selected.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                name = title.isEmpty || title == app ? app : "\(app) — \(title)"
            } else if !window, let display = filter.includedDisplays.first {
                frame = display.frame
                if let screen = NSScreen.screens.first(where: {
                    $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 == display.displayID
                }) { name = screen.localizedName }
            }
        }
        guard !frame.isEmpty, !filter.contentRect.isEmpty else {
            throw CaptureFailure("This source is no longer available. Choose another screen or window.")
        }
        self.title = name
        self.isWindow = window
        self.frame = frame
        self.filter = filter
    }
}

/// One observer per presentation prevents a late callback from a cancelled
/// request from changing the next recording. Keep the picker active through Stop.
@MainActor final class SourcePicker: NSObject, SCContentSharingPickerObserver {
    typealias Completion = (Result<CaptureSource?, Error>) -> Void
    private let window: Bool
    private var completion: Completion?
    private var active = false

    init(window: Bool, completion: @escaping Completion) {
        self.window = window
        self.completion = completion
    }

    static func configuration(window: Bool, bundleID: String?) -> SCContentSharingPickerConfiguration {
        var config = SCContentSharingPickerConfiguration()
        config.allowedPickerModes = window ? .singleWindow : .singleDisplay
        config.excludedBundleIDs = [bundleID].compactMap { $0 }
        config.allowsChangingSelectedContent = false
        return config
    }

    func present() {
        guard !active, completion != nil else { return }
        let picker = SCContentSharingPicker.shared
        picker.defaultConfiguration = Self.configuration(window: window, bundleID: Bundle.main.bundleIdentifier)
        picker.maximumStreamCount = 1
        picker.add(self)
        active = true
        picker.isActive = true
        picker.present(using: window ? .window : .display)
    }

    func close() {
        completion = nil
        guard active else { return }
        active = false
        let picker = SCContentSharingPicker.shared
        picker.remove(self)
        picker.isActive = false
    }

    private func finish(_ outcome: Result<CaptureSource?, Error>) {
        guard let handler = completion else { return }
        completion = nil
        switch outcome {
        case .failure, .success(nil): close()
        case .success(.some): break // Keep consent active until the stream ends.
        }
        handler(outcome)
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        guard stream == nil else { return }
        Task { @MainActor in self.finish(.success(nil)) }
    }

    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        guard stream == nil else { return }
        Task { @MainActor in
            guard self.completion != nil else { return }
            self.finish(Result { try CaptureSource(filter: filter, window: self.window) })
        }
    }

    nonisolated func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor in self.finish(.failure(error)) }
    }
}
