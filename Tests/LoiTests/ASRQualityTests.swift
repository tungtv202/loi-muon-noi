import XCTest
@testable import Loi

final class ASRQualityTests:XCTestCase {
    private func uncertain()->TranscriptSegment {
        TranscriptSegment(id:"suspect",runID:"run",source:"mic",startFrame:80000,endFrame:160000,text:"",
            quality:"uncertain",qualityReason:"INVALID_TIMELINE",unverifiedText:"Not actually spoken")
    }
    func testQuarantinedTextCannotReachTranslationNotesExportOrFilenameContext() async throws {
        let item=uncertain()
        var run=TranscriptionRun(model:"large-v3",gatewayURL:"",gatewayInstance:"");run.segments=[item]
        XCTAssertTrue(run.pendingTranslations.isEmpty)
        var config=Configuration();config.gatewayURL="http://127.0.0.1:1/v1"
        let api=ModelAPI(config:config,key:"")
        let translated=try await api.translateMeeting([item]);XCTAssertTrue(translated.isEmpty)
        let (notes,keys)=try await api.summarize(run)
        XCTAssertFalse(notes.hasContent);XCTAssertTrue(keys.isEmpty)
        var fake=MeetingNotes();fake.points=[EvidenceItem(text:"Invented",segmentIDs:[item.id])]
        XCTAssertTrue(fake.validated(against:[item]).points.isEmpty)
        run.appendNotes(fake,processed:["suspect:1"]);XCTAssertTrue(run.noteBlocks.isEmpty)
        var record=MeetingRecord();record.runs=[run];record.activeRunID=run.id
        XCTAssertFalse(record.markdown.contains("Not actually spoken"))
        XCTAssertTrue(record.markdown.contains("chưa xác nhận"))
        XCTAssertFalse(MeetingExportName.context(record).contains("Not actually spoken"))
    }
    func testCompletedRepairPersistsAndRejectsDuplicateOrStaleResponses() throws {
        let original=uncertain()
        var reply=original
        reply.unverifiedText=nil
        let checked=try XCTUnwrap(original.applyingContext(reply,original:original))
        let restored=try JSONDecoder().decode(TranscriptSegment.self,from:JSONEncoder().encode(checked))
        XCTAssertEqual(restored.contextChecked,true)
        XCTAssertEqual(restored.unverifiedText,original.unverifiedText)
        XCTAssertNil(restored.applyingContext(reply,original:restored))
        reply.quality="recovered";reply.text="Real speech"
        let repaired=try XCTUnwrap(original.applyingContext(reply,original:original))
        XCTAssertEqual(repaired.revision,original.revision+1)
        XCTAssertTrue(repaired.usableForNotes)
        XCTAssertNil(repaired.applyingContext(reply,original:original))
    }
    func testWireMetadataAndLegacySegmentsRoundTrip() throws {
        let wire:[String:Any]=["segmentID":"suspect","runID":"run","sourceID":"mic","startFrame":80000,"endFrame":160000,"text":"","isFinal":true,
            "quality":"uncertain","qualityReason":"INVALID_TIMELINE","unverifiedText":"candidate",
            "qualityEvidence":[["stage":"initial","start":0.0,"end":29.98,"avgLogprob":-0.14,"noSpeech":0.26,"compression":0.89]]]
        let item=try XCTUnwrap(ModelAPI.parseSegment(wire));XCTAssertTrue(item.isUncertain)
        XCTAssertEqual(item.qualityEvidence?.first?.end,29.98)
        XCTAssertEqual(try JSONDecoder().decode(TranscriptSegment.self,from:JSONEncoder().encode(item)),item)
        let legacy=TranscriptSegment(id:"old",runID:"run",source:"mic",startFrame:0,endFrame:80000,text:"Actual speech")
        var obj=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(legacy)) as? [String:Any])
        obj.removeValue(forKey:"quality")
        XCTAssertTrue(try JSONDecoder().decode(TranscriptSegment.self,from:JSONSerialization.data(withJSONObject:obj)).usableForNotes)
    }
    func testRecoveredRevisionBecomesFreshWithoutRepublishingQuarantinedWords() {
        var run=TranscriptionRun(model:"large-v3",gatewayURL:"",gatewayInstance:"");run.segments=[uncertain()]
        XCTAssertTrue(run.pendingTranslations.isEmpty)
        run.segments[0].quality="recovered";run.segments[0].text="Real words";run.segments[0].revision=2
        XCTAssertEqual(run.pendingTranslations.count,1)
        var delta=MeetingNotes();delta.points=[EvidenceItem(text:"Real words",segmentIDs:["suspect"])]
        run.appendNotes(delta,processed:["suspect:2"])
        XCTAssertEqual(run.notesSegmentKeys,["suspect:2"]);XCTAssertEqual(run.noteBlocks.count,1)
    }
    func testContextNeverMixesSourcesOrBridgesGapsAndMasksDictationAudio() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        var record=MeetingRecord()
        for (i,source) in [(0,"mic"),(1,"mic"),(2,"mic"),(1,"system"),(4,"mic")] {
            let name="\(source)_\(i).wav"
            let pcm=Data(repeating:UInt8(i+1),count:160000)
            try TextTools.wav(pcm).write(to:root.appendingPathComponent(name))
            record.chunks.append(AudioChunk(source:source,startFrame:i*80000,frameCount:80000,filename:name))
        }
        record.exclusions=[Exclusion(startFrame:90000,endFrame:100000)]
        let target=try XCTUnwrap(record.chunks.first(where:{$0.source == "mic" && $0.startFrame == 80000}))
        let context=try XCTUnwrap(MeetingAudioContext.build(record:record,target:target,directory:root))
        XCTAssertEqual(context.targetOffsetFrames,80000);XCTAssertEqual(context.pcm.count,480000)
        XCTAssertEqual(context.pcm.subdata(in:180000..<200000),Data(repeating:0,count:20000))
        XCTAssertEqual(context.pcm.prefix(160000),Data(repeating:1,count:160000))
        XCTAssertEqual(context.pcm.suffix(160000),Data(repeating:3,count:160000))
        let isolated=try XCTUnwrap(record.chunks.first(where:{$0.startFrame == 320000}))
        XCTAssertNil(try MeetingAudioContext.build(record:record,target:isolated,directory:root))
    }
    func testRealGatewayQuarantineAndContextRecoveryUseExactOriginalAudio() async throws {
        let env=ProcessInfo.processInfo.environment
        guard let endpoint=env["LOI_QUALITY_GATEWAY_URL"],let token=env["LOI_TEST_TOKEN"],let directory=env["LOI_QUALITY_RECORDING"] else { throw XCTSkip("Explicit isolated quality gateway integration") }
        let root=URL(fileURLWithPath:directory)
        let record=try JSONDecoder().decode(MeetingRecord.self,from:Data(contentsOf:root.appendingPathComponent("manifest.json")))
        let start=Int(env["LOI_QUALITY_START_FRAME"] ?? "")
        let chunk=try XCTUnwrap(record.chunks.first(where:{$0.source == "system" && $0.startFrame == start}))
        var config=Configuration();config.gatewayURL=endpoint;config.asrModel="large-v3"
        let api=ModelAPI(config:config,key:token),run="quality-check-"+UUID().uuidString
        let file=root.appendingPathComponent("audio/"+chunk.filename)
        let first=try await api.transcribe(file:file,runID:run,source:chunk.source,start:chunk.startFrame,model:"large-v3")
        XCTAssertTrue(try XCTUnwrap(first.first).isUncertain)
        XCTAssertTrue(first[0].text.isEmpty);XCTAssertFalse(first[0].qualityEvidence?.isEmpty ?? true)
        let context=try XCTUnwrap(MeetingAudioContext.build(record:record,target:chunk,directory:root.appendingPathComponent("audio")))
        let next=try await api.transcribe(file:file,runID:run,source:chunk.source,start:chunk.startFrame,model:"large-v3",context:context)
        let recovered=try XCTUnwrap(next.first)
        XCTAssertEqual(recovered.quality,"recovered");XCTAssertEqual(recovered.id,first[0].id)
        XCTAssertEqual(recovered.startFrame,chunk.startFrame);XCTAssertEqual(recovered.endFrame,chunk.startFrame+chunk.frameCount)
        XCTAssertFalse(recovered.text.lowercased().contains("subscribe"));XCTAssertFalse(recovered.text.isEmpty)
        if let report=env["LOI_QUALITY_CLIENT_REPORT"] {
            struct Report:Encodable { var first:[TranscriptSegment]; var recovered:[TranscriptSegment] }
            try JSONEncoder().encode(Report(first:first,recovered:next)).write(to:URL(fileURLWithPath:report),options:.atomic)
        }
    }
}
