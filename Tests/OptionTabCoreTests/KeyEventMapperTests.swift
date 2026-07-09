import XCTest
@testable import OptionTabCore

final class KeyEventMapperTests: XCTestCase {
    func testMapsOptionTabKeyDownToSwitcherActivation() {
        var mapper = KeyEventMapper()

        let event = mapper.map(.keyDown(keyCode: .tab, modifiers: [.option], isRepeat: false))

        XCTAssertEqual(event, .optionTab)
    }

    func testMapsOnlyAnActualOptionReleaseToSelectionFinish() {
        var mapper = KeyEventMapper()

        XCTAssertEqual(mapper.map(.flagsChanged(modifiers: [.shift])), .other)
        XCTAssertEqual(mapper.map(.flagsChanged(modifiers: [.option])), .other)
        XCTAssertEqual(mapper.map(.flagsChanged(modifiers: [])), .optionReleased)
    }

    func testMapsExplicitOptionKeyReleaseEvenIfPreviousStateWasMissed() {
        var mapper = KeyEventMapper()

        let event = mapper.map(.modifierKeyChanged(keyCode: .leftOption, modifiers: []))

        XCTAssertEqual(event, .optionReleased)
    }

    func testSwallowsRepeatedTabWhileOptionIsHeld() {
        var mapper = KeyEventMapper()

        let event = mapper.map(.keyDown(keyCode: .tab, modifiers: [.option], isRepeat: true))

        XCTAssertEqual(event, .swallow)
    }

    func testSwallowsTabKeyUpWhileOptionIsHeld() {
        var mapper = KeyEventMapper()

        let event = mapper.map(.keyUp(keyCode: .tab, modifiers: [.option]))

        XCTAssertEqual(event, .swallow)
    }

    func testSwallowsTabKeyUpAfterOptionWasReleasedFromChord() {
        var mapper = KeyEventMapper()

        _ = mapper.map(.keyDown(keyCode: .tab, modifiers: [.option], isRepeat: false))
        _ = mapper.map(.modifierKeyChanged(keyCode: .leftOption, modifiers: []))
        let event = mapper.map(.keyUp(keyCode: .tab, modifiers: []))

        XCTAssertEqual(event, .swallow)
    }

    func testMapsArrowKeysWhileOptionIsHeld() {
        var mapper = KeyEventMapper()

        XCTAssertEqual(mapper.map(.keyDown(keyCode: .leftArrow, modifiers: [.option], isRepeat: false)), .previous)
        XCTAssertEqual(mapper.map(.keyDown(keyCode: .rightArrow, modifiers: [.option], isRepeat: false)), .next)
    }

    func testDetectsOptionTabEvenWhenKeyDownLacksModifierFlag() {
        var mapper = KeyEventMapper()

        _ = mapper.map(.flagsChanged(modifiers: [.option]))
        let event = mapper.map(.keyDown(keyCode: .tab, modifiers: [], isRepeat: false))

        XCTAssertEqual(event, .optionTab)
    }

    func testDetectsArrowNavigationEvenWhenKeyDownLacksModifierFlag() {
        var mapper = KeyEventMapper()

        _ = mapper.map(.flagsChanged(modifiers: [.option]))

        XCTAssertEqual(mapper.map(.keyDown(keyCode: .leftArrow, modifiers: [], isRepeat: false)), .previous)
        XCTAssertEqual(mapper.map(.keyDown(keyCode: .rightArrow, modifiers: [], isRepeat: false)), .next)
    }

    func testDoesNotOverwriteTrackedOptionStateFromKeyDownFlags() {
        var mapper = KeyEventMapper()

        _ = mapper.map(.flagsChanged(modifiers: [.option]))
        _ = mapper.map(.keyDown(keyCode: .tab, modifiers: [], isRepeat: false))
        _ = mapper.map(.keyUp(keyCode: .tab, modifiers: []))
        let release = mapper.map(.flagsChanged(modifiers: []))

        XCTAssertEqual(release, .optionReleased)
    }
}
