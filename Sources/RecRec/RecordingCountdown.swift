import Combine
import Foundation

/// The deadline follows a monotonic clock so a delayed UI tick doesn't add
/// time to the countdown. Cancelling invalidates the action before returning.
@MainActor final class RecordingCountdown: ObservableObject {
    static let seconds = 10
    @Published private(set) var remaining = seconds
    @Published private(set) var preparing: Bool
    private var task: Task<Void, Never>?
    private var action: (() -> Void)?

    init(preparing: Bool = false) {
        self.preparing = preparing
    }

    func start(tick: Duration = .seconds(1), action: @escaping () -> Void) {
        cancel()
        preparing = false
        remaining = Self.seconds
        self.action = action
        let start = ContinuousClock.now
        task = Task { [weak self] in
            for second in 1...Self.seconds {
                do { try await Task.sleep(until: start + tick * second, clock: .continuous) }
                catch { return }
                guard !Task.isCancelled, let self else { return }
                self.remaining = Self.seconds - second
            }
            self?.startNow()
        }
    }

    func startNow() {
        let run = action
        cancel()
        run?()
    }

    func cancel() {
        task?.cancel()
        task = nil
        action = nil
    }
}
