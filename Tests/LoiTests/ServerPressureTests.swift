import XCTest
@testable import Loi
final class ServerPressureTests:XCTestCase {
    func testOnlyActualDelaysWarn() {
        var value=ServerPressure()
        let gpu:[String:Any]=["gpu":["utilization":100,"freeMiB":100,"totalMiB":16000],"asrWaitMs":0]
        XCTAssertNil(value.observe(gpu)); XCTAssertNil(value.observe(gpu))
        XCTAssertNil(value.observe(["asrActiveMs":20000]))
        XCTAssertNotNil(value.observe(["asrActiveMs":20000]))
        XCTAssertNil(value.observe(nil))
        XCTAssertNil(value.observe(["asrWaitMs":3000]))
        XCTAssertNotNil(value.observe(["asrWaitMs":3000]))
        XCTAssertNil(value.observe(gpu))
        XCTAssertTrue(ServerPressure.processing("editing"))
    }
}
