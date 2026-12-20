import XCTest
@testable import Loi

@MainActor final class MeetingLimitTests:XCTestCase {
    private func session() -> AppState {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at:root) }
        let state=AppState(replayMode:true,store:LocalStore(root:root))
        state.config.meetingMicrophone=false
        state.config.meetingSystemAudio=false
        let record=MeetingRecord(manualNotes:"keep notes")
        state.meetings=[record]
        state.activeMeetingID=record.id
        return state
    }
    func testNoResponseSavesAndCloses() async throws {
        let state=session()
        let id=try XCTUnwrap(state.activeMeetingID)
        state.scheduleMeetingLimit(.milliseconds(10),grace:.seconds(1))
        try await Task.sleep(for:.milliseconds(450))
        XCTAssertTrue(state.meetingPaused)
        XCTAssertNotNil(state.limitPrompt)
        await state.resumeMeeting()
        XCTAssertTrue(state.meetingPaused)
        try await Task.sleep(for:.milliseconds(900))
        XCTAssertNil(state.limitPrompt)
        XCTAssertNil(state.activeMeetingID)
        let saved=try XCTUnwrap(state.store.load(MeetingRecord.self,"recordings/\(id)/manifest.json"))
        XCTAssertEqual(saved.state,"completed")
        XCTAssertNotNil(saved.endedAt)
        XCTAssertEqual(saved.manualNotes,"keep notes")
    }
    func testExtensionSurvivesExpiredPromptAndRejectsSecondClick() async throws {
        let state=session()
        state.scheduleMeetingLimit(.milliseconds(10),grace:.seconds(1))
        try await Task.sleep(for:.milliseconds(100))
        let prompt=try XCTUnwrap(state.limitPrompt)
        await state.resolveLimit(prompt,extend:true)
        await state.resolveLimit(prompt,extend:false)
        try await Task.sleep(for:.seconds(1))
        XCTAssertNil(state.limitPrompt)
        XCTAssertEqual(state.meeting?.state,"recording")
        XCTAssertFalse(state.meetingPaused)
        await state.stopMeeting()
    }
    func testPauseKeepsRemainingBudgetAndManualEndCancelsTimeout() async throws {
        let state=session()
        state.scheduleMeetingLimit(.milliseconds(500))
        try await Task.sleep(for:.milliseconds(300))
        await state.pauseMeeting()
        XCTAssertNil(state.limitPrompt)
        await state.resumeMeeting()
        try await Task.sleep(for:.milliseconds(350))
        let prompt=try XCTUnwrap(state.limitPrompt)
        await state.resolveLimit(prompt,extend:false)
        XCTAssertEqual(state.meetings.first?.state,"completed")
        XCTAssertNil(state.limitPrompt)
        XCTAssertNil(state.activeMeetingID)
    }
    func testLegacyConfigDefaultsAndSelectionPersists() throws {
        var config=Configuration()
        XCTAssertEqual(try JSONDecoder().decode(Configuration.self,from:JSONEncoder().encode(config)).effectiveMeetingLimit,90)
        config.meetingLimitMinutes=45
        XCTAssertEqual(try JSONDecoder().decode(Configuration.self,from:JSONEncoder().encode(config)).effectiveMeetingLimit,45)
        config.meetingLimitMinutes=0
        XCTAssertEqual(config.effectiveMeetingLimit,90)
    }
}
