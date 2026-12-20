import XCTest
import Combine
@testable import Loi

final class PerformanceTests:XCTestCase {
    @MainActor func testPreparationSharesWorkExpiresAndSeparatesModels() async throws {
        var now=0.0,calls=0
        let cache=PreparationCache<String,Int>(now:{ now })
        let load: @MainActor () async throws -> Int = { calls += 1; await Task.yield(); return calls }
        async let a=cache.value(for:"large-v3",ttl:30,load:load)
        async let b=cache.value(for:"large-v3",ttl:30,load:load)
        let (first,second)=try await (a,b)
        XCTAssertEqual(first,second); XCTAssertEqual(calls,1)
        _ = try await cache.value(for:"large-v3",ttl:30,load:load)
        XCTAssertEqual(calls,1)
        now=31
        _ = try await cache.value(for:"large-v3",ttl:30,load:load)
        _ = try await cache.value(for:"different-model",ttl:30,load:load)
        XCTAssertEqual(calls,3)
        cache.invalidate()
        _ = try await cache.value(for:"large-v3",ttl:30,load:load)
        XCTAssertEqual(calls,4)
    }

    @MainActor func testFailedPreparationCanRetryAndCancelledCallerCannotConsumeReadyValue() async throws {
        let cache=PreparationCache<String,Int>()
        do { _ = try await cache.value(for:"gateway",ttl:30) { throw APIError.message("offline") }; XCTFail("Expected failure") } catch {}
        let value=try await cache.value(for:"gateway",ttl:30) { 42 }
        XCTAssertEqual(value,42)
        let caller=Task { try await cache.value(for:"gateway",ttl:30) { 0 } }
        caller.cancel()
        do { _ = try await caller.value; XCTFail("Cancellation must be respected even with a warm cache") } catch is CancellationError {} catch { XCTFail("Unexpected error") }
    }

    @MainActor func testAudioSamplesDoNotInvalidateWholeApplication() {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let state=AppState(replayMode:true,store:LocalStore(root:root))
        var parentUpdates=0,meterUpdates=0
        let parent=state.objectWillChange.sink { parentUpdates += 1 }
        let meter=state.audioMeter.objectWillChange.sink { meterUpdates += 1 }
        for n in 0..<100 { state.audioMeter.update(Double(n%20)/20) }
        XCTAssertEqual(parentUpdates,0)
        XCTAssertGreaterThan(meterUpdates,90)
        state.audioMeter.update(.nan); XCTAssertEqual(state.audioMeter.level,0)
        withExtendedLifetime((parent,meter)) {}
    }

    func testBackgroundRecoveryPreservesTranscriptAndClosesInterruptedExclusion() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store=LocalStore(root:root)
        var record=MeetingRecord()
        record.title="Recovery fixture"; record.state="recording"; record.durationFrames=16000
        record.exclusions=[Exclusion(startFrame:8000,endFrame:nil)]
        try store.save(record,"recordings/\(record.id)/manifest.json")
        let recovered=MeetingRecovery.load(root:root)
        XCTAssertEqual(recovered.count,1)
        XCTAssertEqual(recovered[0].id,record.id)
        XCTAssertEqual(recovered[0].title,record.title)
        XCTAssertEqual(recovered[0].state,"interrupted")
        XCTAssertEqual(recovered[0].exclusions.last?.endFrame,16000)
        XCTAssertEqual(store.load(MeetingRecord.self,"recordings/\(record.id)/manifest.json")?.state,"interrupted")
    }
}
