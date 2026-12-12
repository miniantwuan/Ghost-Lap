import Foundation
import Observation

/// One observable model for the app shell, shared by the tab content (RootView), the tab bar (ModeTabBar) and the hold
/// picker through `.environment`. The logic lives in the unit-tested `AppShellState`.
///
/// Why: the 08413a1 simulator probes showed RootView re-rendering (root.tab=history, 7 renders) while ModeTabBar's body
/// never ran again after launch (bar.tab=drive, 2 renders), even with plain values and closures as inputs. With this
/// model the bar reads `tab` itself, so Observation invalidates the bar's own body when it changes instead of relying
/// on the parent re-diffing it. The picker's chips report their frames here too (a preference never reached RootView),
/// and the hold machine reads them when each event arrives.
@Observable
final class AppShellModel {
    private(set) var state: AppShellState
    @ObservationIgnored private let defaults: UserDefaults
    /// The one Settings sheet. Every tab root's gear (`SettingsGearButton`) sets this; RootView presents it.
    var showingSettings = false
    /// The one tutorial cover (launch and Settings replay). RootView presents it; Settings only requests a replay.
    var tutorial: TutorialSession

    init(modeRaw: String, defaults: UserDefaults) {
        var initial = AppShellState()
        initial.modeRaw = modeRaw
        state = initial
        self.defaults = defaults
        tutorial = TutorialSession(seen: defaults.bool(forKey: Tutorial.seenKey))
    }

    func considerLaunch(shouldShow: Bool) {
        var session = tutorial
        session.considerLaunch(shouldShow: shouldShow)
        tutorial = session
    }

    /// Skip or Get started: dismiss the cover and persist `Tutorial.seenKey`.
    func finishTutorial() {
        var session = tutorial
        session.finish()
        tutorial = session
        defaults.set(true, forKey: Tutorial.seenKey)
    }

    /// Close Settings, then present the replay cover once the sheet has dismissed.
    func requestTutorialReplay() {
        var session = tutorial
        session.requestReplay()
        tutorial = session
        showingSettings = false
    }

    func settingsDidDismiss() {
        var session = tutorial
        session.settingsDidDismiss()
        tutorial = session
    }

    var tab: RootTab { state.tab }
    var modeRaw: String {
        get { state.modeRaw }
        set { if state.modeRaw != newValue { state.modeRaw = newValue } }
    }
    var hold: TabHoldMachine { state.hold }
    var chipFrames: [AppMode: CGRect] { state.chipFrames }

    func selectTab(_ item: RootTab) { state.selectTab(item) }
    func centerTapped() { state.centerTapped() }
    @discardableResult
    func handleHold(_ event: TabHoldMachine.Event) -> AppMode? { state.handleHold(event) }
    func holdTrackingEnded() { state.holdTrackingEnded() }
    func holdGestureAbandoned() { state.holdGestureAbandoned() }
    func reportChipFrame(_ mode: AppMode, _ frame: CGRect) { state.reportChipFrame(mode, frame) }

    /// Switches the app mode (callers refuse while a session runs) and saves it under `AppMode.storageKey`, which
    /// every `@AppStorage(AppMode.storageKey)` view observes.
    func selectMode(_ mode: AppMode) {
        modeRaw = mode.rawValue
        defaults.set(mode.rawValue, forKey: AppMode.storageKey)
    }
}
