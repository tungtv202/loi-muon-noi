import XCTest
import Combine
@testable import Loi

final class MeetingAudioActivityTests:XCTestCase {
    @MainActor func testDistinguishesWaitingSilenceSoundAndStalePackets() {
        let meter=MeetingAudioActivity()
        XCTAssertEqual(meter.status(source:"system",at:10),.waiting)
        meter.receive(source:"mic",level:0,at:10)
        meter.receive(source:"system",level:0.4,at:10)
        XCTAssertEqual(meter.status(source:"mic",at:11),.silent)
        XCTAssertEqual(meter.status(source:"system",at:11),.receiving)
        XCTAssertEqual(meter.status(source:"system",at:12.1),.waiting)
        meter.reset()
        XCTAssertEqual(meter.status(source:"mic",at:12.1),.waiting)
    }
    @MainActor func testMeterUpdatesDoNotRedrawApplicationAndClampInvalidLevels() {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:directory) }
        let state=AppState(replayMode:true,store:LocalStore(root:directory))
        var rootUpdates=0
        let subscription=state.objectWillChange.sink { rootUpdates += 1 }
        for i in 0..<100 { state.meetingAudioActivity.receive(source:"system",level:Double(i)/100,at:Double(i)) }
        state.meetingAudioActivity.receive(source:"mic",level:.nan,at:100)
        XCTAssertEqual(state.meetingAudioActivity.samples["mic"]?.level,0)
        state.meetingAudioActivity.receive(source:"system",level:4,at:100)
        XCTAssertEqual(state.meetingAudioActivity.samples["system"]?.level,1)
        XCTAssertEqual(rootUpdates,0)
        withExtendedLifetime(subscription) {}
    }
    func testRouterReportsSystemAndMicrophoneLevelsSeparately() async {
        let router=AudioRouter()
        let sources=expectation(description:"Both source meters"); sources.expectedFulfillmentCount=2
        let dictation=expectation(description:"Dictation meter receives mic only")
        router.onLevel={ level in XCTAssertEqual(level,0); dictation.fulfill() }
        router.onSourceLevel={ source,level in
            if source == "mic" { XCTAssertEqual(level,0) }
            else { XCTAssertEqual(source,"system"); XCTAssertGreaterThan(level,0.9) }
            sources.fulfill()
        }
        router.receive(AudioPacket(source:"mic",hostTime:100,pcm:Data(repeating:0,count:3200)))
        let samples=[Int16](repeating:8000,count:1600)
        router.receive(AudioPacket(source:"system",hostTime:100,pcm:samples.withUnsafeBytes { Data($0) }))
        await fulfillment(of:[sources,dictation],timeout:2)
    }
}
