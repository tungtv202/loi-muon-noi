import Foundation

/// A bounded, contiguous window from one archived source; dictation exclusions remain masked.
struct MeetingAudioContext {
    var pcm:Data
    var targetOffsetFrames:Int
    static func build(record:MeetingRecord,target:AudioChunk,directory:URL) throws -> MeetingAudioContext? {
        let chunks=record.chunks.filter{$0.source == target.source}.sorted{$0.startFrame<$1.startFrame}
        guard let index=chunks.firstIndex(where:{$0.id == target.id}) else { return nil }
        var first=index,last=index,total=target.frameCount
        // Prefer following speech for a truncated/ambiguous five-second boundary, then preceding speech.
        for _ in 0..<2 where last+1<chunks.count {
            let next=chunks[last+1]
            guard chunks[last].startFrame+chunks[last].frameCount == next.startFrame,total+next.frameCount<=480000 else { break }
            last += 1; total += next.frameCount
        }
        for _ in 0..<5 where first>0 {
            let previous=chunks[first-1]
            guard previous.startFrame+previous.frameCount == chunks[first].startFrame,total+previous.frameCount<=480000 else { break }
            first -= 1; total += previous.frameCount
        }
        guard first != last,total-target.frameCount>=80000 else { return nil }
        var pcm=Data()
        for chunk in chunks[first...last] {
            let url=directory.appendingPathComponent(chunk.filename)
            guard url.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL else { throw APIError.message("Đường dẫn audio context không hợp lệ.") }
            let data=try Data(contentsOf:url)
            guard data.count == chunk.frameCount*2+44,data.prefix(4)==Data("RIFF".utf8),data.subdata(in:8..<12)==Data("WAVE".utf8) else { throw APIError.message("Audio context chưa hoàn tất.") }
            let part=data.subdata(in:44..<data.count)
            pcm.append(chunk.source == "mic" ? TextTools.redactPCM(part,startFrame:chunk.startFrame,exclusions:record.exclusions):part)
        }
        return MeetingAudioContext(pcm:pcm,targetOffsetFrames:target.startFrame-chunks[first].startFrame)
    }
}

extension TranscriptSegment {
    func applyingContext(_ result:TranscriptSegment,original:TranscriptSegment)->TranscriptSegment? {
        guard self == original,isUncertain,contextChecked != true,result.id == id else { return nil }
        var checked=self
        if result.quality == "recovered",!result.text.isEmpty {
            checked=result
            checked.revision=revision+1
            checked.qualityEvidence=(qualityEvidence ?? [])+(result.qualityEvidence ?? [])
        } else if !result.isUncertain { return nil }
        else { checked.qualityReason=result.qualityReason; checked.qualityEvidence=(qualityEvidence ?? [])+(result.qualityEvidence ?? []) }
        checked.contextChecked=true
        return checked
    }
}
