import Foundation

/// The center tab's press: a short press is a tap (the button selects Drive); a hold of `holdDuration`
/// shows the mode picker; sliding highlights a mode; releasing on a chip commits it and the following
/// button action is ignored so the hold does not also switch tabs. Pure Foundation, unit tested.
struct TabHoldMachine: Equatable {
    /// Long-press duration (seconds) before the mode picker appears.
    static let holdDuration: TimeInterval = 0.4

    enum Phase: Equatable {
        /// No finger down.
        case idle
        /// Finger down, under the hold threshold (still a tap if released now).
        case pressing
        /// Hold reached: the picker is visible until release.
        case holding
    }

    enum Event: Equatable {
        case pressBegan
        case holdReached
        case dragged(to: CGPoint)
        case released(at: CGPoint?)
        case cancelled
    }

    enum Outcome: Equatable {
        case none
        case showPicker
        case hidePicker
        case commit(AppMode)
    }

    private(set) var phase: Phase = .idle
    private(set) var highlighted: AppMode? = nil
    /// The Button must ignore its action until `consumeTapSuppression()` after a completed hold.
    private(set) var ignoresTap = false

    var pickerVisible: Bool { phase == .holding }

    @discardableResult
    mutating func handle(_ event: Event, frames: [AppMode: CGRect]) -> Outcome {
        switch (phase, event) {
        case (.idle, .pressBegan):
            phase = .pressing
            highlighted = nil
            return .none

        case (.pressing, .pressBegan):
            return .none

        case (.pressing, .holdReached):
            phase = .holding
            ignoresTap = true
            return .showPicker

        case (.pressing, .released), (.pressing, .cancelled):
            phase = .idle
            highlighted = nil
            return .none

        case (.holding, .dragged(let point)):
            highlighted = ModePickerHitTest.mode(at: point, frames: frames)
            return .none

        case (.holding, .holdReached):
            return .none

        case (.holding, .released(let point)):
            let chosen = point.flatMap { ModePickerHitTest.mode(at: $0, frames: frames) }
            phase = .idle
            highlighted = nil
            ignoresTap = true
            return chosen.map { .commit($0) } ?? .hidePicker

        case (.holding, .cancelled):
            phase = .idle
            highlighted = nil
            ignoresTap = true
            return .hidePicker

        default:
            return .none
        }
    }

    /// Call from the center Button's action. Returns true when this press was a hold, so the action must not
    /// also select the Drive tab.
    mutating func consumeTapSuppression() -> Bool {
        defer { ignoresTap = false }
        return ignoresTap
    }
}

/// Root tab identifiers for `RootView`'s custom container. Internal names stay independent of the user-facing labels (Plan, Markers).
enum RootTab: String, Hashable, CaseIterable, Identifiable {
    case history, plan, drive, markers, routes
    var id: String { rawValue }
}

