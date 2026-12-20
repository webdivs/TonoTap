import CoreGraphics
import XCTest

@testable import TonoTap

final class KeyCodeMappingTests: XCTestCase {

    func test_parseSingleFKey() {
        let result = KeyCodeMapping.parse("F6")
        XCTAssertNotNil(result, "F6 should parse successfully")
        XCTAssertEqual(result?.flags, CGEventFlags(), "F6 alone has no modifier flags")
    }

    func test_parseFKeyWithAngleBrackets() {
        let result = KeyCodeMapping.parse("<F6>")
        XCTAssertNotNil(result, "<F6> should parse after stripping angle brackets")
    }

    func test_parseCtrlShiftCombo() {
        let result = KeyCodeMapping.parse("Ctrl+Shift+R")
        XCTAssertNotNil(result)
        XCTAssertTrue(result?.flags.contains(.maskControl) == true)
        XCTAssertTrue(result?.flags.contains(.maskShift) == true)
    }

    func test_parseOptionCombo() {
        let result = KeyCodeMapping.parse("Option+F5")
        XCTAssertNotNil(result)
        XCTAssertTrue(result?.flags.contains(.maskAlternate) == true)
    }

    func test_parseCmdCombo() {
        let result = KeyCodeMapping.parse("Cmd+K")
        XCTAssertNotNil(result)
        XCTAssertTrue(result?.flags.contains(.maskCommand) == true)
    }

    func test_parseAltAliasMatchesOption() {
        let altResult = KeyCodeMapping.parse("Alt+F1")
        let optionResult = KeyCodeMapping.parse("Option+F1")
        XCTAssertNotNil(altResult)
        XCTAssertNotNil(optionResult)
        XCTAssertEqual(altResult?.keyCode, optionResult?.keyCode)
        XCTAssertEqual(altResult?.flags.rawValue, optionResult?.flags.rawValue)
    }

    func test_parseLetter() {
        let result = KeyCodeMapping.parse("A")
        XCTAssertNotNil(result)
    }

    func test_parseInvalidKeyReturnsNil() {
        let result = KeyCodeMapping.parse("NotAKey")
        XCTAssertNil(result, "Unknown key name should return nil")
    }

    func test_parseCaseInsensitiveModifier() {
        let lower = KeyCodeMapping.parse("ctrl+f6")
        let upper = KeyCodeMapping.parse("Ctrl+F6")
        XCTAssertNotNil(lower)
        XCTAssertNotNil(upper)
        XCTAssertEqual(lower?.keyCode, upper?.keyCode)
        XCTAssertEqual(lower?.flags.rawValue, upper?.flags.rawValue)
    }

    func test_allFKeysF1toF20() {
        for n in 1...20 {
            let result = KeyCodeMapping.parse("F\(n)")
            XCTAssertNotNil(result, "F\(n) should be a valid key")
        }
    }

    func test_reverseKeyCodeLookup() {
        // Letters
        XCTAssertEqual(KeyCodeMapping.name(forKeyCode: 0x0F), "R")
        XCTAssertEqual(KeyCodeMapping.name(forKeyCode: 0x00), "A")
        XCTAssertEqual(KeyCodeMapping.name(forKeyCode: 0x06), "Z")
        // Function keys
        XCTAssertEqual(KeyCodeMapping.name(forKeyCode: 0x61), "F6")
        XCTAssertEqual(KeyCodeMapping.name(forKeyCode: 0x7A), "F1")
        // Special keys
        XCTAssertEqual(KeyCodeMapping.name(forKeyCode: 0x31), "Space")
        XCTAssertEqual(KeyCodeMapping.name(forKeyCode: 0x24), "Return")
        // Unknown
        XCTAssertNil(KeyCodeMapping.name(forKeyCode: 0xFF))
    }

    func test_reverseRoundTrip() {
        // Parse a combo, then verify the key name maps back
        let combo = "Cmd+Alt+R"
        let parsed = KeyCodeMapping.parse(combo)
        XCTAssertNotNil(parsed)
        let name = KeyCodeMapping.name(forKeyCode: parsed!.keyCode!)
        XCTAssertEqual(name, "R")
    }

    // MARK: - Modifier-only combos & key counts

    func test_parseModifierOnlyTwoKeys() {
        let result = KeyCodeMapping.parse("Ctrl+Cmd")
        XCTAssertNotNil(result, "Modifier-only combos should parse")
        XCTAssertNil(result?.keyCode, "No main key in a modifier-only combo")
        XCTAssertTrue(result?.flags.contains(.maskControl) == true)
        XCTAssertTrue(result?.flags.contains(.maskCommand) == true)
        XCTAssertEqual(result?.keyCount, 2)
    }

    func test_parseModifierOnlyThreeKeys() {
        let result = KeyCodeMapping.parse("Ctrl+Shift+Cmd")
        XCTAssertNotNil(result)
        XCTAssertNil(result?.keyCode)
        XCTAssertEqual(result?.keyCount, 3)
    }

    func test_keyCountModifierPlusKey() {
        XCTAssertEqual(KeyCodeMapping.parse("Cmd+G")?.keyCount, 2)
        XCTAssertEqual(KeyCodeMapping.parse("Ctrl+Cmd+G")?.keyCount, 3)
        XCTAssertEqual(KeyCodeMapping.parse("F6")?.keyCount, 1)
    }

    func test_parseRejectsTwoNonModifierKeys() {
        XCTAssertNil(KeyCodeMapping.parse("A+B"), "Two main keys is not a valid combo")
    }

    func test_parseEmptyReturnsNil() {
        XCTAssertNil(KeyCodeMapping.parse(""))
    }
}
