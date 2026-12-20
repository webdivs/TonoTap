import XCTest

@testable import TonoTap

final class WordDiffTests: XCTestCase {
    private func changed(_ words: [WordDiff.Word]) -> [String] {
        words.filter(\.changed).map(\.text)
    }

    func testIdenticalTextsHaveNoChanges() {
        let result = WordDiff.compare("send me the deck", "send me the deck")
        XCTAssertTrue(changed(result.a).isEmpty)
        XCTAssertTrue(changed(result.b).isEmpty)
    }

    func testMarksOnlyTheDifferingWords() {
        let result = WordDiff.compare(
            "أرسل لي ملف العرض قبل اجتماع الساعة الثالثة",
            "أرسل لي ملف العرض قبل الاجتماع الساعة تلاتة")
        XCTAssertEqual(changed(result.a), ["اجتماع", "الثالثة"])
        XCTAssertEqual(changed(result.b), ["الاجتماع", "تلاتة"])
    }

    func testPunctuationAndCaseAreIgnored() {
        let result = WordDiff.compare("Hello, world.", "hello world")
        XCTAssertTrue(changed(result.a).isEmpty)
        XCTAssertTrue(changed(result.b).isEmpty)
    }

    func testInsertionIsOnlyMarkedOnTheLongerSide() {
        let result = WordDiff.compare("ship on Monday", "ship build ten on Monday")
        XCTAssertTrue(changed(result.a).isEmpty)
        XCTAssertEqual(changed(result.b), ["build", "ten"])
    }

    func testEmptySideMarksEverythingOnTheOther() {
        let result = WordDiff.compare("", "two words")
        XCTAssertTrue(result.a.isEmpty)
        XCTAssertEqual(changed(result.b), ["two", "words"])
    }

    func testKeepsOriginalWordTextForDisplay() {
        let result = WordDiff.compare("Hello, world.", "hello there")
        XCTAssertEqual(result.a.map(\.text), ["Hello,", "world."])
    }
}
