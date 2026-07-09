import XCTest
@testable import OptionTabCore

final class SelectionAnimationTests: XCTestCase {
    func testChoosesEmotionalAnimationVariantsDeterministicallyFromSeed() {
        let planner = SelectionAnimationPlanner()

        let animation = planner.animation(forStep: 2, seed: 1)

        XCTAssertEqual(animation.name, "curious-hop")
        XCTAssertGreaterThan(animation.duration, 0)
        XCTAssertNotEqual(animation.scale, 1)
    }

    func testAnimationSequenceDoesNotRepeatBackToBack() {
        var sequence = SelectionAnimationSequence(seed: 3)

        let first = sequence.next()
        let second = sequence.next()

        XCTAssertNotEqual(first.name, second.name)
    }

    func testUnseededAnimationSequenceDoesNotRepeatBackToBack() {
        var sequence = SelectionAnimationSequence()

        let first = sequence.next()
        let second = sequence.next()

        XCTAssertNotEqual(first.name, second.name)
    }

    func testUnseededAnimationSequencesCanStartDifferently() {
        let names = (0..<10).map { _ in
            var sequence = SelectionAnimationSequence()
            return sequence.next().name
        }

        let uniqueNames = Set(names)
        XCTAssertGreaterThan(uniqueNames.count, 1, "Unseeded sequences should not all start with the same animation")
    }

    func testAnimationSequenceWithDifferentSeedsCanStartDifferently() {
        var first = SelectionAnimationSequence(seed: 1)
        var second = SelectionAnimationSequence(seed: 2)

        XCTAssertNotEqual(first.next().name, second.next().name)
    }
}
