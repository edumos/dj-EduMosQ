import Controllers
import XCTest

final class SoftTakeoverTests: XCTestCase {
    func testFaderControlsTheValueWhileNothingElseMovesIt() {
        var takeover = SoftTakeover()
        XCTAssertTrue(takeover.accepts(hardware: 0.2, current: 0))
        XCTAssertTrue(takeover.accepts(hardware: 0.21, current: 0.2))
        XCTAssertTrue(takeover.accepts(hardware: 0.211, current: 0.21))
    }

    func testTremblingFaderDoesNotUndoSync() {
        var takeover = SoftTakeover()
        XCTAssertTrue(takeover.accepts(hardware: 0.2, current: 0))
        // SYNC moved the tempo to -0.4; the fader trembles around 0.2.
        XCTAssertFalse(takeover.accepts(hardware: 0.201, current: -0.4))
        XCTAssertFalse(takeover.accepts(hardware: 0.199, current: -0.4))
        XCTAssertFalse(takeover.accepts(hardware: 0.21, current: -0.4))
    }

    func testClearMoveTakesTheValueBack() {
        var takeover = SoftTakeover()
        XCTAssertTrue(takeover.accepts(hardware: 0.2, current: 0))
        XCTAssertFalse(takeover.accepts(hardware: 0.21, current: -0.4))
        XCTAssertTrue(takeover.accepts(hardware: 0.26, current: -0.4))
        XCTAssertTrue(takeover.accepts(hardware: 0.261, current: 0.26))
    }
}
