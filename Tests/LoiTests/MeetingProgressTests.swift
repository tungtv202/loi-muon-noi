import XCTest
@testable import Loi

final class MeetingProgressTests:XCTestCase {
    private func segment(_ id:String,_ text:String,_ start:Int = 0,revision:Int = 1)->TranscriptSegment {
        TranscriptSegment(id:id,runID:"run",source:"system",startFrame:start,endFrame:start+80000,text:text,revision:revision)
    }
    private func run(_ segments:[TranscriptSegment])->TranscriptionRun {
        var run=TranscriptionRun(model:"large-v3",gatewayURL:"http://127.0.0.1:18910/v1",gatewayInstance:"")
        run.segments=segments; return run
    }
    func testTranslationKeepsOriginalAndRejectsStaleRevisionOrText() throws {
        let original=segment("one","There are 9 JEPs in Java 27.")
        let reply=Data(#"{"translations":[{"segmentID":"one","vietnamese":"Có 9 JEP trong Java 27."}]}"#.utf8)
        let translated=try XCTUnwrap(MeetingTranslation.decode(reply,segments:[original],model:"qwen3.5:9b").first)
        var data=run([original]); data.translations[original.id]=translated
        XCTAssertEqual(data.translation(for:original),"Có 9 JEP trong Java 27.")
        XCTAssertEqual(data.segments[0].text,original.text)
        data.segments[0].revision=2
        XCTAssertEqual(data.pendingTranslations.count,1)
        var changed=original; changed.text="There are 8 JEPs in Java 27."
        XCTAssertNil(data.translation(for:changed))
    }
    func testTranslationRejectsUnknownDuplicateAndChangedNumbers() {
        let original=segment("one","Use TLS 1.3 in JDK 27.")
        for json in [
            #"{"translations":[{"segmentID":"unknown","vietnamese":"TLS 1.3 JDK 27"}]}"#,
            #"{"translations":[{"segmentID":"one","vietnamese":"TLS 1.2 JDK 27"}]}"#,
            #"{"translations":[{"segmentID":"one","vietnamese":"TLS 1.3 JDK 27"},{"segmentID":"one","vietnamese":"TLS 1.3 JDK 27"}]}"#,
            #"{"translations":[]}"#
        ] { XCTAssertThrowsError(try MeetingTranslation.decode(Data(json.utf8),segments:[original],model:"local")) }
    }
    func testVietnameseOriginalIsPreservedWithoutAnyGatewayCall() async throws {
        var config=Configuration(); config.gatewayURL="http://127.0.0.1:1/v1"
        let text="Chưa phê duyệt triển khai. Không phát hành JDK 27 hôm nay."
        let source=segment("vi",text)
        let result=try await ModelAPI(config:config,key:"").translateMeeting([source])
        XCTAssertEqual(result.count,1); XCTAssertEqual(result.first?.vietnamese,text)
        XCTAssertEqual(result.first?.original,text)
    }
    func testAppendKeepsEarlierBlocksAndAdvancesOnlyProcessedCoverage() {
        var data=run([segment("a","Do not release today."),segment("b","Add tests.",80000),segment("c","Later source.",160000)])
        var first=MeetingNotes(); first.overview="Chưa phát hành"; first.points=[EvidenceItem(text:"Chưa phát hành hôm nay.",segmentIDs:["a"])]
        data.appendNotes(first,processed:["a:1"])
        let retained=data.noteBlocks[0]
        XCTAssertEqual(data.notesThroughFrame,80000)
        var second=MeetingNotes(); second.overview="Kiểm thử"; second.points=[EvidenceItem(text:"Thêm kiểm thử.",segmentIDs:["b"])]
        data.appendNotes(second,processed:["b:1"])
        XCTAssertEqual(data.noteBlocks.count,2); XCTAssertEqual(data.noteBlocks[0],retained)
        XCTAssertEqual(data.notes.points.count,2); XCTAssertEqual(data.notesThroughFrame,160000)
        data.appendNotes(second,processed:["b:1"])
        XCTAssertEqual(data.noteBlocks.count,2,"Retry must not duplicate a completed block")
        data.appendNotes(MeetingNotes(),processed:["c:1"])
        XCTAssertEqual(data.noteBlocks.count,2); XCTAssertEqual(data.notesThroughFrame,240000)
        XCTAssertEqual(Set(data.notesSegmentKeys),["a:1","b:1","c:1"])
    }
    func testRevisedSourceCannotCommitStaleSummaryOrHideCorrection() {
        var data=run([segment("a","Release today.")])
        var original=MeetingNotes(); original.points=[EvidenceItem(text:"Phát hành hôm nay.",segmentIDs:["a"])]
        data.appendNotes(original,processed:["a:1"])
        data.segments[0]=segment("a","Do not release today.",revision:2)
        var correction=MeetingNotes(); correction.points=[EvidenceItem(text:"Đính chính: không phát hành hôm nay.",segmentIDs:["a"])]
        data.appendNotes(correction,processed:["a:1"])
        XCTAssertEqual(data.noteBlocks.count,1)
        data.appendNotes(correction,processed:["a:2"])
        XCTAssertEqual(data.noteBlocks.count,2)
        XCTAssertEqual(data.noteBlocks[0].notes.points[0].text,"Phát hành hôm nay.")
        XCTAssertTrue(data.noteBlocks[1].notes.points[0].text.contains("không"))
    }
    func testLegacyNotesAndNewFieldsRoundTripWithoutLosingOldSummary() throws {
        var data=run([segment("a","Existing source.")]); data.notes.overview="Ghi chú cũ"; data.notesSegmentKeys=["a:1"]; data.notesThroughFrame=80000
        var object=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(data)) as? [String:Any])
        object.removeValue(forKey:"noteBlocks"); object.removeValue(forKey:"translations")
        var notes=try XCTUnwrap(object["notes"] as? [String:Any]); notes.removeValue(forKey:"points"); object["notes"]=notes
        var loaded=try JSONDecoder().decode(TranscriptionRun.self,from:JSONSerialization.data(withJSONObject:object))
        XCTAssertEqual(loaded.displayedNoteBlocks[0].notes.overview,"Ghi chú cũ")
        loaded.segments.append(segment("b","New source.",80000))
        var delta=MeetingNotes(); delta.overview="Ý mới"; delta.points=[EvidenceItem(text:"Ý mới",segmentIDs:["b"])]; loaded.appendNotes(delta,processed:["b:1"])
        let saved=try JSONDecoder().decode(TranscriptionRun.self,from:JSONEncoder().encode(loaded))
        XCTAssertEqual(saved.noteBlocks.count,2); XCTAssertEqual(saved.noteBlocks[0].id,"legacy-"+data.id)
        XCTAssertEqual(saved.notes.overview,"Ghi chú cũ\n\nÝ mới")
    }
    func testCitationsAreValidatedForPointsAndMeetingASRUsesOriginalLanguage() {
        let source=segment("a","Not approved.")
        var delta=MeetingNotes(); delta.points=[EvidenceItem(text:"valid",segmentIDs:["a"]),EvidenceItem(text:"invented",segmentIDs:["missing"])]
        XCTAssertEqual(delta.validated(against:[source]).points.map(\.text),["valid"])
        XCTAssertEqual(ModelAPI.recognitionLanguage(purpose:"meeting"),"auto")
        XCTAssertEqual(ModelAPI.recognitionLanguage(purpose:"dictation"),"vi-en")
    }
    func testRealMeetingTranslationAndAppendOnGateway() async throws {
        guard ProcessInfo.processInfo.environment["LOI_MEETING_TEXT_GATEWAY"] == "1",let key=ProcessInfo.processInfo.environment["LOI_TEST_TOKEN"] else {
            throw XCTSkip("Set LOI_MEETING_TEXT_GATEWAY and LOI_TEST_TOKEN for máy chủ integration")
        }
        var config=Configuration()
        config.gatewayURL=ProcessInfo.processInfo.environment["LOI_MEETING_TEST_GATEWAY_URL"] ?? config.gatewayURL
        let api=ModelAPI(config:config,key:key)
        let a=segment("fixture-a","There are 9 JEPs in Java 27.")
        let b=segment("fixture-b","Deployment has not been approved yet. The release date for JDK 27 is still undecided.",80000)
        var data=run([a,b])
        let translated=try await api.translateMeeting(data.segments)
        XCTAssertEqual(translated.count,2)
        let negative=try XCTUnwrap(translated.first(where:{$0.segmentID == b.id}))
        XCTAssertTrue(negative.vietnamese.contains("không") || negative.vietnamese.contains("chưa"))
        for value in translated { data.translations[value.segmentID]=value }
        let (first,covered)=try await api.summarize(data)
        XCTAssertFalse(first.points.isEmpty)
        XCTAssertTrue(first.decisions.isEmpty,"Not-yet-approved is a status, not a rejection decision")
        XCTAssertTrue(first.points.contains {$0.text.contains("chưa")})
        data.appendNotes(first,processed:covered)
        let kept=try XCTUnwrap(data.noteBlocks.first)
        data.segments.append(segment("fixture-c","A decision was made to postpone the release. Action item: Linh is assigned to fix API authentication.",160000))
        let (second,more)=try await api.summarize(data)
        XCTAssertFalse(second.decisions.isEmpty)
        XCTAssertTrue(second.actions.contains {$0.owner == "Linh"})
        data.appendNotes(second,processed:more)
        XCTAssertEqual(data.noteBlocks.count,2); XCTAssertEqual(data.noteBlocks[0],kept)
        XCTAssertEqual(data.notesSegmentKeys.count,3)
        if let path=ProcessInfo.processInfo.environment["LOI_MEETING_TEXT_REPORT"] {
            struct Report:Encodable { var translations:[MeetingTranslation]; var blocks:[MeetingNoteBlock] }
            try JSONEncoder().encode(Report(translations:translated,blocks:data.noteBlocks)).write(to:URL(fileURLWithPath:path),options:.atomic)
        }
    }
    func testRealMeetingASRAutoPreservesEnglish() async throws {
        let env=ProcessInfo.processInfo.environment
        guard env["LOI_MEETING_TEXT_GATEWAY"] == "1",let key=env["LOI_TEST_TOKEN"],let path=env["LOI_MEETING_ASR_AUDIO"] else { throw XCTSkip("Set meeting integration audio/token for real ASR") }
        var config=Configuration(); config.gatewayURL=env["LOI_MEETING_TEST_GATEWAY_URL"] ?? config.gatewayURL
        let result=try await ModelAPI(config:config,key:key).transcribe(file:URL(fileURLWithPath:path),runID:"language-check-"+UUID().uuidString,source:"system",start:0,model:"large-v3",purpose:"meeting")
        let text=result.map(\.text).joined(separator:" ")
        XCTAssertTrue(text.lowercased().contains("java")); XCTAssertTrue(text.lowercased().contains("there"))
        if let report=env["LOI_MEETING_ASR_REPORT"] { try JSONEncoder().encode(result).write(to:URL(fileURLWithPath:report),options:.atomic) }
    }
}
