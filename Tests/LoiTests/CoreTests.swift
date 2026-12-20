import XCTest
import AVFoundation
import CoreMedia
@testable import Loi

final class CoreTests:XCTestCase {
    func testSystemAudioStereoRightChannelSurvivesMonoConversion() throws {
        let frames=4800
        let format=AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:48000,channels:2,interleaved:true)!
        var samples=[Float](repeating:0,count:frames*2)
        for i in 0..<frames { samples[i*2+1]=0.4 }
        let data=samples.withUnsafeBytes{Data($0)}
        var block:CMBlockBuffer?
        XCTAssertEqual(CMBlockBufferCreateWithMemoryBlock(allocator:kCFAllocatorDefault,memoryBlock:nil,blockLength:data.count,blockAllocator:kCFAllocatorDefault,customBlockSource:nil,offsetToData:0,dataLength:data.count,flags:0,blockBufferOut:&block),noErr)
        let copyStatus=data.withUnsafeBytes{CMBlockBufferReplaceDataBytes(with:$0.baseAddress!,blockBuffer:block!,offsetIntoDestination:0,dataLength:data.count)}
        XCTAssertEqual(copyStatus,noErr)
        var sample:CMSampleBuffer?
        XCTAssertEqual(CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator:kCFAllocatorDefault,dataBuffer:block!,formatDescription:format.formatDescription,sampleCount:frames,presentationTimeStamp:CMTime(value:0,timescale:48000),packetDescriptions:nil,sampleBufferOut:&sample),noErr)
        let converter=PCMConverter()
        var pcm=try XCTUnwrap(converter.convert(try XCTUnwrap(sample)))
        pcm.append(converter.flush())
        XCTAssertTrue((3000...3400).contains(pcm.count),"Output bytes: \(pcm.count)")
        let rms=pcm.withUnsafeBytes { raw -> Double in
            let values=raw.bindMemory(to:Int16.self)
            return sqrt(values.reduce(0.0){$0+pow(Double($1)/32768,2)}/Double(values.count))
        }
        XCTAssertGreaterThan(rms,0.1,"Right-channel speech must not disappear during mono conversion.")
    }
    func testDictionaryBoundariesUnicodeAndNoCascading() {
        let entries=[DictionaryEntry(canonical:"TypeScript",aliases:["filescript"]),DictionaryEntry(canonical:"WRONG",aliases:["TypeScript"])]
        XCTAssertEqual(TextTools.applyDictionary("filescript xfilescript filescript2",entries:entries),"TypeScript xfilescript filescript2")
        XCTAssertNotNil(TextTools.correction(original:"Dùng Qwen2 hôm nay",edited:"Dùng Qwen3 hôm nay"))
        XCTAssertNil(TextTools.correction(original:"một hai ba bốn năm sáu",edited:"viết lại toàn bộ câu khác hẳn"))
    }
    func testPolishGuardsNumbersAndNegation() {
        XCTAssertFalse(TextTools.safePolish(original:"Không deploy 401",edited:"Deploy 403"))
        XCTAssertFalse(TextTools.safePolish(original:"Chưa đồng ý",edited:"Đồng ý"))
        XCTAssertFalse(TextTools.safePolish(original:"Cộng hòa xã hội chủ nghĩa Việt Nam",edited:"Socialist Republic of Vietnam"))
        XCTAssertTrue(TextTools.safePolish(original:"À không deploy 401",edited:"Không deploy 401."))
    }
    func testTimestampGateBeforeArchiveAndAfterRelease() {
        let gate=AudioGate()
        XCTAssertTrue(gate.begin(100.3)); gate.listen(100.4); gate.end(100.7)
        let raw=Data(repeating:0x55,count:32000)
        let (meeting,dict)=gate.route(AudioPacket(source:"mic",hostTime:100,pcm:raw))
        XCTAssertEqual(meeting.subdata(in:10000..<22000),Data(repeating:0,count:12000))
        XCTAssertEqual(meeting.prefix(8000),raw.prefix(8000))
        XCTAssertEqual(meeting.suffix(8000),raw.suffix(8000))
        XCTAssertEqual(dict.count,1)
        XCTAssertTrue((9596...9604).contains(dict[0].1.count))
        let (system,_)=gate.route(AudioPacket(source:"system",hostTime:100,pcm:raw))
        XCTAssertEqual(system,raw)
    }
    func testWarmupDoesNotCreateDictationAudioAndLateEventFailsClosed() {
        let gate=AudioGate(),raw=Data(repeating:1,count:32000)
        XCTAssertTrue(gate.begin(10)); gate.end(10.9)
        let (_,dict)=gate.route(AudioPacket(source:"mic",hostTime:10,pcm:raw))
        XCTAssertTrue(dict.isEmpty)
        XCTAssertFalse(gate.begin(10.8))
        let (meeting,_)=gate.route(AudioPacket(source:"mic",hostTime:11,pcm:raw))
        XCTAssertEqual(meeting,Data(repeating:0,count:32000))
    }
    func testArchiveFiniteChunksAndRecovery() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let archive=try AudioArchive(directory:root,origin:100)
        for index in 0..<62 { archive.append(AudioPacket(source:"mic",hostTime:100+Double(index)/10,pcm:Data(repeating:7,count:3200))) }
        await archive.stop()
        let chunks=try AudioArchive.recover(directory:root)
        XCTAssertEqual(chunks.count,2)
        XCTAssertEqual(chunks.map(\.frameCount).reduce(0,+),99200)
        XCTAssertTrue(chunks.allSatisfy{$0.frameCount<=80000})
        var partial=TextTools.wav(Data()); partial.append(Data(repeating:0,count:3200))
        try partial.write(to:root.appendingPathComponent("system_0.partial"))
        let recovered=try AudioArchive.recover(directory:root)
        XCTAssertEqual(recovered.first{$0.source == "system"}?.frameCount,1600)
        let wav=try Data(contentsOf:root.appendingPathComponent("system_0.wav"))
        XCTAssertEqual(wav.subdata(in:40..<44),Data([0x80,0x0c,0,0]))
    }
    func testPrivacySurvivesArchiveAndRetranscriptionMask() async throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let archive=try AudioArchive(directory:root,origin:100),router=AudioRouter()
        router.setArchive(archive,sources:["mic","system"])
        XCTAssertTrue(router.gate.begin(100.3)); router.gate.listen(100.4); router.gate.end(100.7)
        let raw=Data(repeating:0x55,count:32000)
        router.receive(AudioPacket(source:"mic",hostTime:100,pcm:raw))
        router.receive(AudioPacket(source:"system",hostTime:100,pcm:raw))
        await router.drain(); await archive.stop()
        let mic=try Data(contentsOf:root.appendingPathComponent("mic_0.wav"))
        let system=try Data(contentsOf:root.appendingPathComponent("system_0.wav"))
        XCTAssertEqual(mic.subdata(in:10044..<22044),Data(repeating:0,count:12000))
        XCTAssertEqual(system.subdata(in:44..<system.count),raw)
        let masked=TextTools.redactPCM(raw,startFrame:1000,exclusions:[Exclusion(startFrame:2600,endFrame:4200)])
        XCTAssertEqual(masked.subdata(in:3200..<6400),Data(repeating:0,count:3200))
        XCTAssertEqual(masked.prefix(3200),raw.prefix(3200))
    }
    func testSilenceAdvancesSummaryCoverageWithoutCallingTextModel() async throws {
        var config=Configuration(); config.gatewayURL="http://127.0.0.1:1/v1"
        var run=TranscriptionRun(model:"turbo",gatewayURL:config.gatewayURL,gatewayInstance:"")
        run.segments=[TranscriptSegment(id:"silence",runID:run.id,source:"mic",startFrame:0,endFrame:80000,text:"")]
        let (notes,processed)=try await ModelAPI(config:config,key:"").summarize(run)
        XCTAssertEqual(notes,run.notes); XCTAssertEqual(processed,["silence:1"])
    }
    func testRecognitionScoreRetainsVietnameseAccents() {
        XCTAssertEqual(RecognitionScore.compare(reference:"Cộng hòa, Việt Nam!",hypothesis:"cộng hòa việt nam").errors,0)
        XCTAssertEqual(RecognitionScore.compare(reference:"độc lập tự do",hypothesis:"đập đập tự do").errors,2)
    }
    func testNotesRejectUnknownCitations() {
        let segment=TranscriptSegment(id:"ok",runID:"run",source:"mic",startFrame:0,endFrame:16000,text:"Chưa chốt.")
        var notes=MeetingNotes()
        notes.decisions=[EvidenceItem(text:"Bịa",segmentIDs:["missing"])]
        XCTAssertTrue(notes.validated(against:[segment]).decisions.isEmpty)
    }
    func testStorePreservesOldRunWhileStaging() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store=LocalStore(root:root)
        let old=TranscriptionRun(model:"turbo",gatewayURL:"local",gatewayInstance:"máy chủ")
        var newer=TranscriptionRun(model:"large-v3",gatewayURL:"local",gatewayInstance:"máy chủ"); newer.state="staging"
        var record=MeetingRecord(); record.runs=[old,newer]; record.activeRunID=old.id
        record.exclusions=[Exclusion(startFrame:100,endFrame:900)]
        try store.save(record,"meeting.json")
        let loaded=try XCTUnwrap(store.load(MeetingRecord.self,"meeting.json"))
        XCTAssertEqual(loaded.activeRunID,old.id); XCTAssertEqual(loaded.runs.count,2)
        XCTAssertEqual(loaded.exclusions,record.exclusions)
    }
}

final class RealGatewayTests:XCTestCase {
    private func authenticatedClient() throws -> ModelAPI {
        let env=ProcessInfo.processInfo.environment
        guard env["LOI_REAL_GATEWAY"] == "1",let token=env["LOI_TEST_TOKEN"],let endpoint=env["LOI_TEST_GATEWAY_URL"] else { throw XCTSkip("Set explicit test endpoint/token") }
        var config=Configuration();config.gatewayURL=endpoint
        return ModelAPI(config:config,key:token)
    }
    @MainActor func testActualSwiftClientStreaming() async throws {
        guard let path=ProcessInfo.processInfo.environment["LOI_TEST_AUDIO"] else { throw XCTSkip("Set LOI_TEST_AUDIO for streaming.") }
        let api=try authenticatedClient()
        _ = try await api.health(); let catalog=try await api.catalog(); XCTAssertFalse(catalog.isEmpty)
        try await api.warm(role:"asr",model:api.config.asrModel)
        let connection=StreamingConnection()
        var partials=0
        connection.onSegment={ segment in if !segment.isFinal { partials += 1 } }
        try await connection.open(api:api,purpose:"dictation",run:UUID().uuidString,sources:["dictation"],vocabulary:"")
        let wav=try Data(contentsOf:URL(fileURLWithPath:path)),pcm=wav.subdata(in:44..<wav.count)
        for offset in stride(from:0,to:pcm.count,by:3200) {
            connection.send(pcm.subdata(in:offset..<min(offset+3200,pcm.count)),slot:0,startFrame:offset/2)
            try await Task.sleep(nanoseconds:100_000_000)
        }
        let release=Date(); let result=try await connection.finish(); connection.close()
        XCTAssertTrue(result.contains{!$0.text.isEmpty}); XCTAssertGreaterThan(partials,0)
        print("Native gateway client: partials=\(partials), release_final_ms=\(Int(Date().timeIntervalSince(release)*1000))")
    }
    @MainActor func testActualSwiftClientText() async throws {
        let api=try authenticatedClient()
        let polished=try await api.polish("À ừ mình chưa muốn deploy production hôm nay API trả 401 không phải 403",dictionary:[])
        XCTAssertTrue(TextTools.safePolish(original:"mình chưa muốn deploy production hôm nay API trả 401 không phải 403",edited:polished))
        let national="Cộng hòa xã hội chủ nghĩa Việt Nam độc lập, tự do, hạnh phúc."
        let nationalEdited=try await api.polish(national,dictionary:[])
        XCTAssertTrue(TextTools.safePolish(original:national,edited:nationalEdited))
        XCTAssertLessThanOrEqual(RecognitionScore.compare(reference:national,hypothesis:nationalEdited).errors,1)
        print("Vietnamese polish fixture:",nationalEdited)
        let badRewrite=try await api.preservesMeaning(original:"Công hành xã hội chủ nghĩa Việt Nam đập đập tự do hình phúc.",edited:"Công nhân xã hội chủ nghĩa Việt Nam đập phá tự do hình phúc.")
        XCTAssertFalse(badRewrite)
        let goodRewrite=try await api.preservesMeaning(original:"À mình chưa muốn deploy hôm nay API trả 401 không phải 403",edited:"Mình chưa muốn deploy hôm nay vì API trả 401, không phải 403.")
        XCTAssertTrue(goodRewrite)
        var run=TranscriptionRun(model:api.config.asrModel,gatewayURL:Configuration().gatewayURL,gatewayInstance:"")
        run.notesThroughFrame=999999 // Backfill is older than the previous watermark.
        run.segments=[TranscriptSegment(id:"evidence-backend",runID:run.id,source:"system",startFrame:0,endFrame:16000,text:"Thống nhất sửa backend trước khi thay đổi giao diện."),TranscriptSegment(id:"evidence-unconfirmed",runID:run.id,source:"mic",startFrame:16000,endFrame:32000,text:"Chưa chốt ngày deploy. Chưa giao ai phụ trách.")]
        let (notes,processed)=try await api.summarize(run)
        XCTAssertEqual(processed.count,2)
        XCTAssertTrue(notes.decisions.contains{$0.text.lowercased().contains("backend")})
        XCTAssertTrue(notes.actions.allSatisfy{$0.owner == nil && $0.due == nil})

    }
}

final class ResamplingTests:XCTestCase {
    private func sample(rate:Double,channels:Int,start:Int,frames:Int) throws -> CMSampleBuffer {
        let format=AVAudioFormat(commonFormat:.pcmFormatFloat32,sampleRate:rate,channels:AVAudioChannelCount(channels),interleaved:true)!
        var data=[Float](repeating:0,count:frames*channels)
        for frame in 0..<frames { for channel in 0..<channels { data[frame*channels+channel]=Float(sin(2*Double.pi*440*Double(frame+start)/rate))*0.25 } }
        let bytes=data.withUnsafeBytes{Data($0)}
        var block:CMBlockBuffer?
        XCTAssertEqual(CMBlockBufferCreateWithMemoryBlock(allocator:kCFAllocatorDefault,memoryBlock:nil,blockLength:bytes.count,blockAllocator:kCFAllocatorDefault,customBlockSource:nil,offsetToData:0,dataLength:bytes.count,flags:0,blockBufferOut:&block),noErr)
        XCTAssertEqual(bytes.withUnsafeBytes{CMBlockBufferReplaceDataBytes(with:$0.baseAddress!,blockBuffer:block!,offsetIntoDestination:0,dataLength:bytes.count)},noErr)
        var output:CMSampleBuffer?
        XCTAssertEqual(CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator:kCFAllocatorDefault,dataBuffer:block!,formatDescription:format.formatDescription,sampleCount:frames,presentationTimeStamp:CMTime(value:Int64(start),timescale:Int32(rate)),packetDescriptions:nil,sampleBufferOut:&output),noErr)
        return try XCTUnwrap(output)
    }
    func testTimestampGapStartsNewTimelineInsteadOfMovingAudioEarlier() throws {
        let converter=PCMConverter()
        let first=try sample(rate:48000,channels:2,start:0,frames:4800)
        _ = try XCTUnwrap(converter.convert(first))
        _ = converter.flush()
        let afterGap=try sample(rate:48000,channels:2,start:96000,frames:4800)
        XCTAssertTrue(converter.startsNewTimeline(afterGap))
        _ = try XCTUnwrap(converter.convert(afterGap))
        XCTAssertEqual(converter.outputHostTime,2,accuracy:0.0001)
    }
    func testShortPacketsAt44100And48000KeepDurationAndOutputClock() throws {
        for rate in [44100.0,48000.0] {
            let converter=PCMConverter(),frames=Int(rate/100)
            var pcm=Data(),expectedTime=0.0
            for block in 0..<100 {
                if let converted=converter.convert(try sample(rate:rate,channels:2,start:block*frames,frames:frames)) {
                    XCTAssertEqual(converter.outputHostTime,expectedTime,accuracy:0.0001)
                    pcm.append(converted); expectedTime += Double(converted.count/2)/16000
                }
            }
            let tail=converter.flush()
            XCTAssertEqual(converter.outputHostTime,expectedTime,accuracy:0.0001)
            pcm.append(tail)
            XCTAssertEqual(pcm.count/2,16000,accuracy:2)
            let positiveCrossings=pcm.withUnsafeBytes { raw -> Int in
                let values=raw.bindMemory(to:Int16.self)
                return (1..<values.count).filter{values[$0-1] <= 0 && values[$0]>0}.count
            }
            XCTAssertEqual(positiveCrossings,440,accuracy:2)
        }
    }
}
