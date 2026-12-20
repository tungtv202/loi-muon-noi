import XCTest
@testable import Loi

final class ShiftTranslationTests:XCTestCase {
    func testEitherOrderAndSingleRelease() {
        for key in [ShiftTranslationGesture.Key.command,.menu] {
            var g=ShiftTranslationGesture()
            g.press(key,shifted:true,time:0)
            XCTAssertEqual(g.release(key,time:0.2),.translate)
            XCTAssertNil(g.release(key,time:0.3))
            g.press(key,shifted:false,time:1)
            g.rightShiftDown()
            XCTAssertEqual(g.release(key,time:1.2),.translate)
            g.press(key,shifted:false,time:2)
            XCTAssertEqual(g.release(key,time:2.1),.dictate)
        }
    }
    func testTypingAndMixedKeysCancel() {
        var g=ShiftTranslationGesture()
        g.press(.command,shifted:true,time:0)
        g.cancel()
        XCTAssertNil(g.release(.command,time:0.2))
        g.press(.command,shifted:false,time:1)
        g.press(.menu,shifted:false,time:1.1)
        XCTAssertNil(g.release(.command,time:1.2))
        XCTAssertNil(g.release(.menu,time:1.3))
        g.press(.menu,shifted:false,time:2)
        XCTAssertNil(g.release(.menu,time:4))
    }
}
