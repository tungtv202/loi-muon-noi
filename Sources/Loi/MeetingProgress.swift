import Foundation
import NaturalLanguage

enum MeetingSummaryDelta {
    static func decode(_ data:Data) throws -> MeetingNotes {
        struct Response:Decodable {
            struct Item:Decodable { var kind:String; var text:String; var segmentIDs:[String]; var owner:String?; var due:String? }
            var overview:String; var items:[Item]
        }
        let response=try JSONDecoder().decode(Response.self,from:data)
        var notes=MeetingNotes(); notes.overview=response.overview
        for item in response.items {
            let evidence=EvidenceItem(text:item.text,segmentIDs:item.segmentIDs,owner:item.owner,due:item.due)
            switch item.kind {
            case "point":notes.points.append(evidence)
            case "decision":notes.decisions.append(evidence)
            case "action":notes.actions.append(evidence)
            case "question":notes.questions.append(evidence)
            default:throw APIError.message("Loại ghi chú không hợp lệ.")
            }
        }
        return notes
    }
}

struct MeetingTranslation:Codable,Equatable {
    var segmentID:String
    var revision:Int
    var original:String
    var vietnamese:String
    var model:String
    static func vietnameseOriginal(_ segment:TranscriptSegment,model:String)->MeetingTranslation? {
        let recognizer=NLLanguageRecognizer(); recognizer.processString(segment.text)
        guard recognizer.dominantLanguage == .vietnamese else { return nil }
        return MeetingTranslation(segmentID:segment.id,revision:segment.revision,original:segment.text,vietnamese:segment.text,model:model)
    }
    func matches(_ segment:TranscriptSegment)->Bool {
        segmentID == segment.id && revision == segment.revision && original == segment.text && !vietnamese.isEmpty
    }
    static func decode(_ data:Data,segments:[TranscriptSegment],model:String) throws -> [MeetingTranslation] {
        struct Response:Decodable { struct Item:Decodable { var segmentID:String; var vietnamese:String }; var translations:[Item] }
        let response=try JSONDecoder().decode(Response.self,from:data)
        guard !response.translations.isEmpty || segments.isEmpty else { throw APIError.message("Chưa có bản dịch.") }
        var seen=Set<String>()
        let numbers=try NSRegularExpression(pattern:"[0-9]+(?:[.,][0-9]+)*")
        func digits(_ text:String)->[String] { numbers.matches(in:text,range:NSRange(text.startIndex...,in:text)).map { (text as NSString).substring(with:$0.range) } }
        return try response.translations.map { item in
            guard seen.insert(item.segmentID).inserted,let source=segments.first(where:{$0.id == item.segmentID}),
                  !item.vietnamese.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  item.vietnamese.count < source.text.count*6+200,digits(item.vietnamese) == digits(source.text) else {
                throw APIError.message("Bản dịch chưa khớp đoạn gốc; sẽ thử lại.")
            }
            return MeetingTranslation(segmentID:source.id,revision:source.revision,original:source.text,vietnamese:item.vietnamese,model:model)
        }
    }
}
struct MeetingNoteBlock:Identifiable,Codable,Equatable {
    var id=UUID().uuidString
    var segmentKeys:[String]
    var startFrame:Int
    var endFrame:Int
    var notes:MeetingNotes
}
extension MeetingNotes {
    var hasContent:Bool { !overview.isEmpty || !points.isEmpty || !decisions.isEmpty || !actions.isEmpty || !questions.isEmpty }
    func appending(_ delta:MeetingNotes)->MeetingNotes {
        var next=self
        func merged(_ old:[EvidenceItem],_ new:[EvidenceItem])->[EvidenceItem] {
            var result=old
            for item in new {
                if let i=result.firstIndex(where:{RecognitionScore.tokens($0.text) == RecognitionScore.tokens(item.text)}) {
                    for id in item.segmentIDs where !result[i].segmentIDs.contains(id) { result[i].segmentIDs.append(id) }
                } else { result.append(item) }
            }
            return result
        }
        if !delta.overview.isEmpty,!next.overview.components(separatedBy:"\n\n").contains(delta.overview) {
            next.overview += (next.overview.isEmpty ? "":"\n\n")+delta.overview
        }
        for topic in delta.topics where !next.topics.contains(topic) { next.topics.append(topic) }
        next.points=merged(points,delta.points); next.decisions=merged(decisions,delta.decisions)
        next.actions=merged(actions,delta.actions); next.questions=merged(questions,delta.questions)
        return next
    }
}
extension TranscriptionRun {
    func translation(for segment:TranscriptSegment)->String? {
        guard let value=translations[segment.id],value.matches(segment) else { return nil }
        return value.vietnamese
    }
    var pendingTranslations:[TranscriptSegment] {
        segments.filter { $0.usableForNotes && !$0.text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && translation(for:$0) == nil }
            .sorted { $0.startFrame < $1.startFrame }
    }
    var displayedNoteBlocks:[MeetingNoteBlock] {
        if !noteBlocks.isEmpty {
            return noteBlocks.compactMap { block in
                let current=segments.filter { block.segmentKeys.contains("\($0.id):\($0.revision)") }
                var value=block; value.notes=block.id.hasPrefix("legacy-") ? block.notes:block.notes.validated(against:current)
                return value.notes.hasContent ? value:nil
            }.sorted { $0.startFrame == $1.startFrame ? $0.id < $1.id:$0.startFrame < $1.startFrame }
        }
        return notes.hasContent ? [MeetingNoteBlock(id:"legacy-"+id,segmentKeys:notesSegmentKeys,startFrame:0,endFrame:notesThroughFrame,notes:notes)]:[]
    }
    mutating func appendNotes(_ delta:MeetingNotes,processed:[String]) {
        let wanted=Set(processed).subtracting(notesSegmentKeys)
        let covered=segments.filter { $0.isFinal && !$0.isUncertain && wanted.contains("\($0.id):\($0.revision)") }
        guard !covered.isEmpty,covered.count == wanted.count else { return }
        // Retain the pre-upgrade summary as the first block, rather than losing it on first append.
        if noteBlocks.isEmpty,notes.hasContent { noteBlocks=displayedNoteBlocks }
        let keys=covered.map { "\($0.id):\($0.revision)" }
        notesSegmentKeys += keys
        notesThroughFrame=max(notesThroughFrame,covered.map(\.endFrame).max() ?? 0)
        let valid=delta.validated(against:covered)
        if valid.hasContent {
            noteBlocks.append(MeetingNoteBlock(segmentKeys:keys,startFrame:covered.map(\.startFrame).min() ?? 0,endFrame:covered.map(\.endFrame).max() ?? 0,notes:valid))
            notes=displayedNoteBlocks.reduce(MeetingNotes()) { $0.appending($1.notes) }
        }
    }
}

extension MeetingNotes {
    var citedIDs:Set<String> { Set((points+decisions+actions+questions).flatMap(\.segmentIDs)) }
}

extension TranscriptionRun {
    var effectiveNotes:MeetingNotes {
        noteBlocks.isEmpty ? notes.validated(against:segments):displayedNoteBlocks.reduce(MeetingNotes()) { $0.appending($1.notes) }
    }
}
