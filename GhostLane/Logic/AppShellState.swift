import Foundation

/// The app shell's state, shared by the tab content (RootView) and the tab bar (ModeTabBar) through the observable
/// `AppShellModel` (GhostLane/Views): the selected tab, the app mode, the center-tab hold machine and the mode
/// picker's chip frames. A pure value type so the logic is unit tested on Linux (Observation does not link there).
struct AppShellState: Equatable {
    var tab: RootTab = .drive
    /// Mirrors `@AppStorage(AppMode.storageKey)` (RootView keeps it in sync).
    var modeRaw: String = ""
    private(set) var hold = TabHoldMachine()
    /// Chip frames in `ModeTabBar.space`, reported by `ModePickerOverlay`.
    private(set) var chipFrames: [AppMode: CGRect] = [:]

    mutating func selectTab(_ item: RootTab) {
        tab = item
    }

    /// The center Button's tap: dropped right after a completed hold, otherwise it opens the Drive tab.
    mutating func centerTapped() {
        if hold.consumeTapSuppression() { return }
        tab = .drive
    }

    /// Runs the hold machine with the chip frames as they are now. Returns the mode to commit, if any.
    @discardableResult
    mutating func handleHold(_ event: TabHoldMachine.Event) -> AppMode? {
        if case .commit(let mode) = hold.handle(event, frames: chipFrames) { return mode }
        return nil
    }

    /// The long press ended before the hold fired (a short tap): back to idle so the next press starts clean.
    mutating func holdTrackingEnded() {
        if hold.phase == .pressing {
            hold.handle(.cancelled, frames: chipFrames)
        }
    }

    /// The hold gesture stopped tracking without a release reaching `handleHold` (SwiftUI does not call `onEnded`
    /// when it cancels a gesture). A picker still up from a reached hold is hidden, so it can never stay on screen.
    /// ModeTabBar calls this one main-queue turn after tracking ends, so a normal release, which goes to `.idle`
    /// first, is never turned into a cancel.
    mutating func holdGestureAbandoned() {
        if hold.phase == .holding {
            hold.handle(.cancelled, frames: chipFrames)
        }
    }

    mutating func reportChipFrame(_ mode: AppMode, _ frame: CGRect) {
        if chipFrames[mode] != frame { chipFrames[mode] = frame }
    }
}
