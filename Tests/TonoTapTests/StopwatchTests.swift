import XCTest

@testable import TonoTap

final class StopwatchTests: XCTestCase {

    func test_markAndDelta() throws {
        let sw = Stopwatch()
        sw.mark("start")
        Thread.sleep(forTimeInterval: 0.05)
        sw.mark("end")

        let delta = try XCTUnwrap(sw.delta("start", "end"))
        XCTAssertGreaterThanOrEqual(delta, 0.04, "Delta should reflect ~50ms sleep")
        XCTAssertLessThan(delta, 1.0, "Delta should be well under 1s")
    }

    func test_deltaReturnsNilForMissingMark() {
        let sw = Stopwatch()
        sw.mark("start")
        XCTAssertNil(sw.delta("start", "missing"), "Delta with missing mark should be nil")
        XCTAssertNil(sw.delta("missing", "start"), "Delta with missing mark should be nil")
    }

    func test_resetClearsMark() {
        let sw = Stopwatch()
        sw.mark("start")
        sw.reset()
        XCTAssertNil(sw.delta("start", "start"), "After reset, marks should be cleared")
    }

    func test_multipleMarks() throws {
        let sw = Stopwatch()
        sw.mark("a")
        Thread.sleep(forTimeInterval: 0.02)
        sw.mark("b")
        Thread.sleep(forTimeInterval: 0.02)
        sw.mark("c")

        let ab = try XCTUnwrap(sw.delta("a", "b"))
        let bc = try XCTUnwrap(sw.delta("b", "c"))
        let ac = try XCTUnwrap(sw.delta("a", "c"))

        XCTAssertGreaterThan(ab, 0)
        XCTAssertGreaterThan(bc, 0)
        XCTAssertGreaterThan(ac, ab, "a→c should be longer than a→b")
    }
}
