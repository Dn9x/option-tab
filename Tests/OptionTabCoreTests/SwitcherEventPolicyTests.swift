import XCTest
@testable import OptionTabCore

final class SwitcherEventPolicyTests: XCTestCase {
    func testDoesNotConsumeOptionReleaseWhenNoSwitcherSessionIsActive() {
        let policy = SwitcherEventPolicy()

        let decision = policy.decision(for: .optionReleased, hasActiveSession: false)

        XCTAssertEqual(decision, .passThrough)
    }

    func testConsumesOptionReleaseWhenSwitcherSessionIsActive() {
        let policy = SwitcherEventPolicy()

        let decision = policy.decision(for: .optionReleased, hasActiveSession: true)

        XCTAssertEqual(decision, .finishSelection)
    }

    func testDoesNotConsumeEscapeWhenNoSwitcherSessionIsActive() {
        let policy = SwitcherEventPolicy()

        let decision = policy.decision(for: .cancel, hasActiveSession: false)

        XCTAssertEqual(decision, .passThrough)
    }

    func testArrowNavigationOnlyConsumesWhenSessionIsActive() {
        let policy = SwitcherEventPolicy()

        XCTAssertEqual(policy.decision(for: .next, hasActiveSession: false), .passThrough)
        XCTAssertEqual(policy.decision(for: .previous, hasActiveSession: false), .passThrough)
        XCTAssertEqual(policy.decision(for: .next, hasActiveSession: true), .advance)
        XCTAssertEqual(policy.decision(for: .previous, hasActiveSession: true), .retreat)
    }

    func testSwallowConsumesChordEventsEvenAfterSessionEnds() {
        let policy = SwitcherEventPolicy()

        XCTAssertEqual(policy.decision(for: .swallow, hasActiveSession: false), .consume)
        XCTAssertEqual(policy.decision(for: .swallow, hasActiveSession: true), .consume)
    }
}
