import XCTest
@testable import Loi

final class MicrophoneReadinessTests:XCTestCase {
    func testOpeningAndEmptyCallbacksAreNotReadyButSilentPCMIs() {
        var ready=MicrophoneReadiness(); let id=UUID()
        ready.begin(id,at:100)
        XCTAssertNil(ready.firstPCM)
        XCTAssertFalse(ready.receive(id,at:100.1,frames:0))
        XCTAssertFalse(ready.receive(id,at:99.9,frames:160))
        // The controller counts PCM frames, not RMS or detected speech.
        XCTAssertTrue(ready.receive(id,at:100.2,frames:160))
        XCTAssertEqual(ready.firstPCM,100.2)
        XCTAssertFalse(ready.receive(id,at:100.3,frames:160))
        XCTAssertFalse(ready.timedOut(id,at:200))
    }
    func testStopBeforeFirstSampleCannotBecomeReadyOrTimeOut() {
        var ready=MicrophoneReadiness(); let id=UUID()
        ready.begin(id,at:0); ready.stop()
        XCTAssertFalse(ready.receive(id,at:1,frames:160))
        XCTAssertFalse(ready.timedOut(id,at:20))
    }
    func testOldSessionCannotMarkNewOneReady() {
        var ready=MicrophoneReadiness(); let old=UUID(),next=UUID()
        ready.begin(old,at:0); ready.stop(); ready.begin(next,at:1)
        XCTAssertFalse(ready.receive(old,at:2,frames:160))
        XCTAssertTrue(ready.receive(next,at:2,frames:160))
    }
    func testNoCallbackHasBoundedReadinessDeadline() {
        var ready=MicrophoneReadiness(); let id=UUID()
        ready.begin(id,at:10)
        XCTAssertFalse(ready.timedOut(id,at:17.99))
        XCTAssertTrue(ready.timedOut(id,at:18))
        XCTAssertFalse(ready.timedOut(UUID(),at:20))
    }
}
