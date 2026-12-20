import XCTest
@testable import Loi

final class StartupAudioTests:XCTestCase {
    func testDelayedConnectionPreservesBeginningAndOrderIncludingNewAudioDuringDrain() throws {
        var buffer=StartupAudioBuffer()
        let prefix=Data((0..<40000).map { UInt8($0 % 251) })
        let tail=Data(repeating:0xab,count:3200)
        try buffer.append(prefix)
        var sent=try XCTUnwrap(buffer.take())
        XCTAssertEqual(sent,prefix.prefix(32000))
        // A live packet arrives while the network sender is suspended.
        try buffer.append(tail)
        while let chunk=buffer.take() { sent.append(chunk) }
        XCTAssertEqual(sent,prefix+tail)
        XCTAssertEqual(buffer.count,0)
        XCTAssertNil(buffer.take())
    }
    func testStopBeforeGatewayReadyStillRetainsEntireUtteranceAndMasksMeeting() throws {
        let gate=AudioGate()
        var buffer=StartupAudioBuffer()
        XCTAssertTrue(gate.begin(100)); gate.listen(100)
        let utterance=Data((0..<32000).map { UInt8($0 % 251) })
        // The release event arrives before the delayed router callback/network readiness.
        gate.end(101)
        let (meeting,parts)=gate.route(AudioPacket(source:"mic",hostTime:100,pcm:utterance))
        XCTAssertEqual(meeting,Data(repeating:0,count:utterance.count))
        for (_,pcm) in parts { try buffer.append(pcm) }
        XCTAssertEqual(buffer.take(),utterance)
        XCTAssertNil(buffer.take())
    }
    func testOverflowFailsExplicitlyWithoutDiscardingPrefixAndResetIsIsolated() throws {
        var buffer=StartupAudioBuffer(limit:8)
        let first=Data([1,2,3,4,5,6])
        try buffer.append(first)
        XCTAssertThrowsError(try buffer.append(Data([7,8,9,10])))
        XCTAssertEqual(buffer.take(),first)
        buffer=StartupAudioBuffer(limit:8)
        try buffer.append(Data([11,12]))
        XCTAssertEqual(buffer.take(),Data([11,12]))
    }
    func testCancelledMicrophoneStartCannotBecomeReady() throws {
        let request=MicStartRequest()
        XCTAssertNoThrow(try request.check())
        request.cancel()
        XCTAssertThrowsError(try request.check()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertNotEqual(request.id,MicStartRequest().id)
    }
}
