import Foundation

/// When to open the SwiftData store at launch (see `Services/AppStore.swift`).
///
/// `UIApplication.isProtectedDataAvailable` can read `false` during `App` initialization, before any
/// scene is active, even on a phone that is already unlocked. Waiting only for
/// `protectedDataDidBecomeAvailable` then hangs: that notification does not fire when protected
/// data did not *become* available — it already was. The UI stays on "Waiting for your phone to
/// unlock..." until the user locks and unlocks (TestFlight build 9dd9722).
///
/// Rule: never skip the open attempt just because the flag is false, and never block the UI on that
/// notification alone. Retry when the scene becomes active. Only wait (instead of falling back to
/// the in-memory store) after an open attempt failed while protected data is still unavailable,
/// which is the genuine post-reboot-before-first-unlock case.
enum LaunchStorePolicy {
    enum Decision: Equatable {
        /// Try to open the on-disk store now. Do not sit on a waiting screen.
        case openImmediately
        /// The scene is active and protected data is still unavailable: a real lock (or the moment
        /// after a reboot, before the first unlock). Wait rather than using the temporary store.
        case waitForProtectedData
    }

    /// - Parameters:
    ///   - protectedDataAvailable: `UIApplication.shared.isProtectedDataAvailable`
    ///   - sceneIsActive: true once a scene has become active. False during `App` / `AppStore` init.
    static func decision(protectedDataAvailable: Bool, sceneIsActive: Bool) -> Decision {
        if protectedDataAvailable { return .openImmediately }
        // Early in launch the flag is untrustworthy: try to open rather than block the UI.
        if !sceneIsActive { return .openImmediately }
        return .waitForProtectedData
    }

    /// After an attempt to open the on-disk store failed. If protected data is unavailable, retry
    /// later instead of switching to the temporary in-memory store (which would show a misleading
    /// "could not open saved data" banner — R4-L4).
    static func shouldRetryRatherThanFallback(protectedDataAvailable: Bool) -> Bool {
        !protectedDataAvailable
    }

    static let startingMessage = "Starting..."
    static let waitingForUnlockMessage = "Waiting for your phone to unlock..."

    static func statusMessage(protectedDataAvailable: Bool, sceneIsActive: Bool) -> String {
        decision(protectedDataAvailable: protectedDataAvailable, sceneIsActive: sceneIsActive) == .waitForProtectedData
            ? waitingForUnlockMessage
            : startingMessage
    }
}
