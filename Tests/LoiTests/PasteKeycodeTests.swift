import XCTest
@testable import Loi

final class PasteKeycodeTests:XCTestCase {
    func testUsesActualCommandLayoutInsteadOfPhysicalANSIPosition() {
        XCTAssertEqual(PasteKeycode.findV { $0 == 47 ? "v":nil },47)
        XCTAssertEqual(PasteKeycode.findV { $0 == 13 ? "V":nil },13)
    }
    func testMissingLayoutFallsBackToANSIWithoutAcceptingMultiCharacterOrDeadKey() {
        XCTAssertEqual(PasteKeycode.findV { _ in nil },9)
        XCTAssertEqual(PasteKeycode.findV { _ in "vv" },9)
        XCTAssertEqual(PasteKeycode.findV { _ in "´" },9)
    }
    @MainActor func testCurrentOSLayoutReturnsAValidKey() {
        XCTAssertLessThan(PasteKeycode.current(),128)
    }
}
