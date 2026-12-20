import AppKit
import SwiftUI

/// Renders the production row/timeline views offscreen; no model, microphone, store or hotkeys.
@MainActor enum MeetingDesignPreview {
    static func render(to url:URL) throws {
        let original=["There are 9 JEPs in Java 27.","Do not release JDK 27 today. The release date is still undecided.","Compact Object Headers reduce memory usage."]
        let translated=["Có 9 JEP trong Java 27.","Không phát hành JDK 27 hôm nay. Ngày phát hành vẫn chưa được quyết định.","Compact Object Headers giúp giảm mức sử dụng bộ nhớ."]
        let segments=original.enumerated().map { index,text in TranscriptSegment(id:"preview-\(index)",runID:"preview",source:"system",startFrame:index*320000,endFrame:(index+1)*320000,text:text) }
        let blocks=segments.enumerated().map { index,source -> MeetingNoteBlock in
            var notes=MeetingNotes()
            notes.points=[EvidenceItem(text:translated[index],segmentIDs:[source.id])]
            if index == 1 { notes.questions=[EvidenceItem(text:"Chưa chốt ngày phát hành.",segmentIDs:[source.id])] }
            return MeetingNoteBlock(segmentKeys:["\(source.id):1"],startFrame:source.startFrame,endFrame:source.endFrame,notes:notes)
        }
        let view=HStack(alignment:.top,spacing:18) {
            VStack(alignment:.leading,spacing:18) {
                HStack { Text("Cuộc trò chuyện").font(.headline); Spacer(); Text("Lời gốc · Tiếng Việt").font(.caption).foregroundStyle(.secondary) }
                ForEach(Array(segments.enumerated()),id:\.element.id) { index,source in
                    MeetingTranscriptRow(segment:source,translation:translated[index],play:{})
                    Divider()
                }
            }.padding(22).frame(width:590).background(.white,in:RoundedRectangle(cornerRadius:20))
            VStack(alignment:.leading,spacing:18) {
                HStack { Text("Ý chính").font(.headline); Spacer(); Text("3 phần đã chốt").font(.caption).foregroundStyle(.secondary) }
                MeetingNotesTimeline(blocks:blocks,segments:segments,play:{ _ in })
            }.padding(22).frame(width:330).background(.white,in:RoundedRectangle(cornerRadius:20))
        }.padding(24).background(AppTheme.sunset.canvas).environment(\.loiTheme,.sunset).environment(\.colorScheme,.light)
        let renderer=ImageRenderer(content:view); renderer.scale=2
        guard let cg=renderer.cgImage else { throw APIError.message("Không vẽ được preview.") }
        let bitmap=NSBitmapImageRep(cgImage:cg)
        guard let png=bitmap.representation(using:.png,properties:[:]) else { throw APIError.message("Không xuất được preview.") }
        try png.write(to:url,options:.atomic)
    }
}
