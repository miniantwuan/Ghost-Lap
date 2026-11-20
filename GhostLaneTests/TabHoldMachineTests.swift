import Foundation
import XCTest
@testable import GhostLane

final class TabHoldMachineTests: XCTestCase {
    private let frames: [AppMode: CGRect] = [
        .drive: CGRect(x: 0, y: -70, width: 80, height: 58),
        .onFoot: CGRect(x: 86, y: -70, width: 80, height: 58),
        .track: CGRect(x: 172, y: -70, width: 80, height: 58),
    ]
    private var onFootPoint: CGPoint { CGPoint(x: 120, y: -40) }
    private var offPoint: CGPoint { CGPoint(x: 120, y: 40) }

    func testHoldDurationIsFourTenths() {
        XCTAssertEqual(TabHoldMachine.holdDuration, 0.4, accuracy: 0.000_1)
    }

    func testShortPressIsATapAndDoesNotOpenThePicker() {
        var machine = TabHoldMachine()
        XCTAssertEqual(machine.handle(.pressBegan, frames: frames), .none)
        XCTAssertEqual(machine.phase, .pressing)
        XCTAssertFalse(machine.pickerVisible)
        XCTAssertFalse(machine.ignoresTap)
        XCTAssertEqual(machine.handle(.released(at: nil), frames: frames), .none)
        XCTAssertEqual(machine.phase, .idle)
        XCTAssertFalse(machine.consumeTapSuppression(), "a short press must still let the Button select Drive")
    }

    func testHoldOpensThePickerAndTheFollowingTapIsIgnored() {
        var machine = TabHoldMachine()
        _ = machine.handle(.pressBegan, frames: frames)
        XCTAssertEqual(machine.handle(.holdReached, frames: frames), .showPicker)
        XCTAssertTrue(machine.pickerVisible)
        XCTAssertTrue(machine.ignoresTap)
        XCTAssertEqual(machine.handle(.released(at: offPoint), frames: frames), .hidePicker)
        XCTAssertFalse(machine.pickerVisible)
        XCTAssertNil(machine.highlighted)
        XCTAssertTrue(machine.consumeTapSuppression(), "a completed hold must not also fire the Button")
        XCTAssertFalse(machine.consumeTapSuppression(), "suppression is one-shot")
    }

    func testReleaseOnAChipCommitsItAndSuppressesTheTap() {
        var machine = TabHoldMachine()
        _ = machine.handle(.pressBegan, frames: frames)
        _ = machine.handle(.holdReached, frames: frames)
        XCTAssertEqual(machine.handle(.dragged(to: onFootPoint), frames: frames), .none)
        XCTAssertEqual(machine.highlighted, .onFoot)
        XCTAssertEqual(machine.handle(.released(at: onFootPoint), frames: frames), .commit(.onFoot))
        XCTAssertEqual(machine.phase, .idle)
        XCTAssertNil(machine.highlighted)
        XCTAssertTrue(machine.consumeTapSuppression())
    }

    func testCancelAfterHoldHidesThePickerAndSuppressesTheTap() {
        var machine = TabHoldMachine()
        _ = machine.handle(.pressBegan, frames: frames)
        _ = machine.handle(.holdReached, frames: frames)
        _ = machine.handle(.dragged(to: onFootPoint), frames: frames)
        XCTAssertEqual(machine.handle(.cancelled, frames: frames), .hidePicker)
        XCTAssertFalse(machine.pickerVisible)
        XCTAssertNil(machine.highlighted)
        XCTAssertTrue(machine.consumeTapSuppression())
    }

    func testCancelBeforeHoldIsStillATap() {
        var machine = TabHoldMachine()
        _ = machine.handle(.pressBegan, frames: frames)
        XCTAssertEqual(machine.handle(.cancelled, frames: frames), .none)
        XCTAssertEqual(machine.phase, .idle)
        XCTAssertFalse(machine.consumeTapSuppression())
    }

    func testDragBeforeHoldDoesNotHighlight() {
        var machine = TabHoldMachine()
        _ = machine.handle(.pressBegan, frames: frames)
        XCTAssertEqual(machine.handle(.dragged(to: onFootPoint), frames: frames), .none)
        XCTAssertNil(machine.highlighted)
        XCTAssertFalse(machine.pickerVisible)
    }

    func testFiveTabsStayDistinct() {
        XCTAssertEqual(RootTab.allCases, [.history, .plan, .drive, .markers, .routes])
        var tab = RootTab.history
        for item in RootTab.allCases {
            tab = item
            XCTAssertEqual(tab, item)
        }
    }
}
