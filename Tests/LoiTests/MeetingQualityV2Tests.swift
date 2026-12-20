import XCTest
@testable import Loi

final class MeetingQualityV2Tests:XCTestCase {
    func testLanguageAndVocabularyPersistWithoutChangingLegacyRuns() throws {
        var config=Configuration()
        XCTAssertEqual(config.asrModel,"large-v3")
        XCTAssertEqual(config.effectiveMeetingLanguage,"en")
        XCTAssertEqual(config.effectiveMeetingVocabulary,"")
        config.meetingVocabulary=""
        let decoded=try JSONDecoder().decode(Configuration.self,from:JSONEncoder().encode(config))
        XCTAssertEqual(decoded.effectiveMeetingVocabulary,"")
        config.meetingLanguage="auto"
        XCTAssertEqual(config.effectiveMeetingLanguage,"auto")
        var run=TranscriptionRun(model:"large-v3",gatewayURL:"local",gatewayInstance:"")
        run.language="en"
        var json=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(run)) as? [String:Any])
        json.removeValue(forKey:"language")
        XCTAssertEqual(try JSONDecoder().decode(TranscriptionRun.self,from:JSONSerialization.data(withJSONObject:json)).language,"auto")
        XCTAssertEqual(ModelAPI.recognitionLanguage(purpose:"meeting",language:"en"),"en")
        XCTAssertEqual(ModelAPI.recognitionLanguage(purpose:"dictation",language:"en"),"vi-en")
    }

    func testActualMeetingSnapshotHasNoEmptyOrStaleCitationsAndIsOrdered() throws {
        let env=ProcessInfo.processInfo.environment
        guard let path=env["LOI_MEETING_SNAPSHOT"] else { throw XCTSkip("Local meeting snapshot required") }
        let meeting=try JSONDecoder().decode(MeetingRecord.self,from:Data(contentsOf:URL(fileURLWithPath:path)))
        let run=try XCTUnwrap(meeting.activeRun)
        XCTAssertFalse(run.noteBlocks.isEmpty)
        let items=run.displayedNoteBlocks.flatMap { $0.notes.points+$0.notes.decisions+$0.notes.actions+$0.notes.questions }
        XCTAssertFalse(items.isEmpty)
        let ids=Set(run.segments.filter(\.usableForNotes).map(\.id))
        XCTAssertTrue(items.allSatisfy { $0.segmentIDs.allSatisfy { ids.contains($0) } })
        let times=run.displayedNoteBlocks.map(\.startFrame)
        XCTAssertEqual(times,times.sorted())
        let summary=run.effectiveNotes
        XCTAssertTrue((summary.points+summary.actions+summary.decisions+summary.questions).allSatisfy { $0.segmentIDs.allSatisfy { ids.contains($0) } })
    }

    @MainActor func testManualCorrectionInvalidatesDerivedTextAndUndoCreatesNewRevision() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let state=AppState(replayMode:true,store:LocalStore(root:root))
        let original=TranscriptSegment(id:"a",runID:"run",source:"mic",startFrame:0,endFrame:80000,text:"Release today.")
        var run=TranscriptionRun(model:"large-v3",gatewayURL:"local",gatewayInstance:""); run.id="run";run.segments=[original]
        var notes=MeetingNotes();notes.points=[EvidenceItem(text:"Release",segmentIDs:["a"])]
        run.appendNotes(notes,processed:["a:1"])
        var meeting=MeetingRecord();meeting.runs=[run];meeting.activeRunID=run.id; state.meetings=[meeting]
        state.editMeetingSegment(meeting.id,runID:"run",original:original,text:"Do not release today.")
        let corrected=try XCTUnwrap(state.meetings[0].activeRun?.segments.first)
        XCTAssertEqual(corrected.revision,2)
        XCTAssertEqual(state.meetings[0].activeRun?.effectiveNotes.points.count,0)
        state.editMeetingSegment(meeting.id,runID:"run",original:original,text:"stale")
        XCTAssertEqual(state.meetings[0].activeRun?.segments.first?.text,corrected.text)
        state.editMeetingSegment(meeting.id,runID:"run",original:corrected,text:nil,undo:true)
        XCTAssertEqual(state.meetings[0].activeRun?.segments.first?.text,original.text)
        XCTAssertEqual(state.meetings[0].activeRun?.segments.first?.revision,3)
    }

    func testActualMeetingNotesThroughGateway() async throws {
        let env=ProcessInfo.processInfo.environment
        guard let path=env["LOI_REPLAY_SNAPSHOT"],let key=env["LOI_TEST_TOKEN"] else { throw XCTSkip("Completed audio replay/token required") }
        let meeting=try JSONDecoder().decode(MeetingRecord.self,from:Data(contentsOf:URL(fileURLWithPath:path)))
        var run=try XCTUnwrap(meeting.activeRun)
        var cfg=Configuration();cfg.gatewayURL="http://127.0.0.1:18912/v1"
        let api=ModelAPI(config:cfg,key:key)
        let health=try await api.request("health")
        XCTAssertTrue((health["meetingLanguages"] as? [String] ?? []).contains("en"))
        while run.segments.contains(where:{$0.usableForNotes && !run.notesSegmentKeys.contains("\($0.id):\($0.revision)")}) {
            let count=run.notesSegmentKeys.count
            let (notes,keys)=try await api.summarize(run)
            run.appendNotes(notes,processed:keys)
            XCTAssertGreaterThan(run.notesSegmentKeys.count,count)
            if run.notesSegmentKeys.count == count { break }
            if let output=env["LOI_REPLAY_NOTES_REPORT"] { try JSONEncoder().encode(run).write(to:URL(fileURLWithPath:output),options:.atomic) }
        }
        XCTAssertFalse(run.effectiveNotes.points.isEmpty)
        XCTAssertTrue(run.effectiveNotes.decisions.isEmpty,"The sample is an encouragement, not a confirmed decision")
        let ids=Set(run.segments.filter(\.usableForNotes).map(\.id))
        XCTAssertTrue(run.displayedNoteBlocks.allSatisfy { $0.notes.citedIDs.isSubset(of:ids) })
        let uncertain=run.segments.filter { $0.isUncertain }.map(\.id)
        XCTAssertTrue(run.effectiveNotes.citedIDs.isDisjoint(with:Set(uncertain)))
    }
}
