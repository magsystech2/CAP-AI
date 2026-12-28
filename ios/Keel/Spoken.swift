import SwiftUI
import KeelCore

/// What VoiceOver says about something that just happened. Said on return when LineCut was away.
@MainActor enum Spoken {
    private static var waiting: String?
    private static var watch: (any NSObjectProtocol)?

    static func say(_ text: String) {
        guard UIApplication.shared.applicationState != .active else { post(text); return }
        waiting = text
        guard watch == nil else { return }
        watch = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                guard waiting != nil else { return }
                Task {
                    // VoiceOver reads the screen first, which would talk over this.
                    try? await Task.sleep(for: .seconds(1.5))
                    guard UIApplication.shared.applicationState == .active, let text = waiting else { return }
                    waiting = nil
                    post(text)
                }
            }
        }
    }

    /// For what is still going on. News that came in meanwhile matters more.
    static func remind(_ text: String) { if waiting == nil { say(text) } }

    private static func post(_ text: String) {
        var words = AttributedString(text)
        words.accessibilitySpeechAnnouncementPriority = .high // or the button that was pressed is read over it
        AccessibilityNotification.Announcement(words).post()
    }

    static func tenths(_ seconds: Double) -> String {
        Duration.seconds(max(0, seconds)).formatted(.units(allowed: [.minutes, .seconds], width: .wide, fractionalPart: .show(length: 1)))
    }
    static func time(_ seconds: Double) -> String {
        Duration.seconds(Int(max(0, seconds).rounded())).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }
}

extension View {
    /// Says how things stand when the person comes back from another app.
    func saysOnReturn(_ text: @escaping () -> String?) -> some View {
        onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            if let text = text() { Spoken.remind(text) }
        }
    }
}

/// Slow work that must survive a visit to another app.
@MainActor enum Away {
    /// How often the person has left, so work can tell whether it was interrupted.
    private(set) static var count = 0
    static func watch() {
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { count += 1 }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Notices.clear() }
        }
    }

    private final class Hold { var id = UIBackgroundTaskIdentifier.invalid }

    /// Asks the system for the time it allows, and starts over on return when that wasn't enough.
    static func finish<T: Sendable>(_ name: String, isGood: (T) -> Bool = { _ in true }, _ work: () async throws -> T) async throws -> T {
        let hold = Hold()
        func release() { if hold.id != .invalid { UIApplication.shared.endBackgroundTask(hold.id); hold.id = .invalid } }
        defer { release() }
        for _ in 0..<3 {
            release()
            hold.id = UIApplication.shared.beginBackgroundTask(withName: name) {
                MainActor.assumeIsolated {
                    Notices.post("LineCut is paused", "Open it again to carry on with your video.")
                    release()
                }
            }
            let before = count, wasAway = UIApplication.shared.applicationState == .background
            func wasInterrupted() -> Bool { wasAway || count != before }
            do {
                let result = try await work()
                if isGood(result) || !wasInterrupted() { return result }
            } catch {
                guard wasInterrupted(), !(error is CancellationError), !Task.isCancelled else { throw error }
            }
            while UIApplication.shared.applicationState == .background { try await Task.sleep(for: .seconds(0.3)) }
        }
        return try await work()
    }
}
