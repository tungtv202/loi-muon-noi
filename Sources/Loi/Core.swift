import Foundation
import Carbon

struct Shortcut: Codable, Equatable {
    var key: UInt32
    var modifiers: UInt32
    var label: String
    static let defaults = [Shortcut(key: 37, modifiers: 0x1000 | 0x800, label: "⌃⌥L"), Shortcut(key: 49, modifiers: 0x1000 | 0x800, label: "⌃⌥Space"), Shortcut(key: 2, modifiers: 0x1000 | 0x800, label: "⌃⌥D")]
    static let menuKey=Shortcut(key:UInt32(kVK_ContextualMenu),modifiers:0,label:"Menu")
    static let translationDefault=Shortcut(key:17,modifiers:0x1000 | 0x100,label:"⌘⌃T")
}
struct Configuration: Codable, Equatable {
    var gatewayURL = "http://127.0.0.1:18910/v1"
    var sshHost:String?
    var effectiveSSHHost:String { (sshHost ?? "").trimmingCharacters(in:.whitespacesAndNewlines) }
    var manageTunnel = false
    var asrModel = "large-v3"
    var textModel = "qwen3.5:9b"
    var microphoneUID = ""
    var systemApplication = ""
    var polish = true
    var insertAutomatically = true
    var warmOnLaunch = true // Legacy Codable field; preparation is now always maintained while running.
    var menuBarOnly = false
    var meetingLimitMinutes:Int?
    static let meetingVocabularyDefault = ""
    var meetingLanguage:String?
    var meetingVocabulary:String?
    var effectiveMeetingLanguage:String { meetingLanguage == "auto" ? "auto":"en" }
    var effectiveMeetingVocabulary:String {
        var seen=Set<String>()
        return (meetingVocabulary ?? Self.meetingVocabularyDefault).components(separatedBy:CharacterSet(charactersIn:",\n"))
            .map { $0.trimmingCharacters(in:.whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }.joined(separator:", ")
    }
    var meetingMicrophone = true
    var meetingSystemAudio = true
    var microphoneFallback = false
    var shortcuts = Shortcut.defaults
    var translationShortcut:Shortcut?
    var effectiveTranslationShortcut:Shortcut { translationShortcut ?? .translationDefault }
    var dictationTrigger:DictationTrigger? = .rightCommand
    var toggleBinding:Shortcut? {
        switch effectiveDictationTrigger {
        case .contextMenu,.rightCommandAndMenu: return .menuKey
        case .customShortcut: return shortcuts[2]
        case .leftCommand,.rightCommand: return nil
        }
    }
    var registeredShortcuts:[Shortcut] {
        var bindings=shortcuts
        if let toggleBinding { bindings[2]=toggleBinding }
        return bindings
    }
    var themeID:String?
    var effectiveTheme:AppTheme { themeID.flatMap(AppTheme.init(rawValue:)) ?? .forest }
    var effectiveDictationTrigger:DictationTrigger { dictationTrigger ?? .rightCommand }
}
struct DictionaryEntry: Identifiable, Codable, Equatable {
    var id = UUID()
    var canonical: String
    var aliases: [String]
    var enabled = true
}
struct Correction: Identifiable, Equatable {
    var id = UUID()
    var original: String
    var replacement: String
}
enum TextTools {
    static func correction(original: String, edited: String) -> Correction? {
        let a = original.split(whereSeparator: \.isWhitespace).map(String.init)
        let b = edited.split(whereSeparator: \.isWhitespace).map(String.init)
        var start = 0
        while start < min(a.count, b.count), a[start] == b[start] { start += 1 }
        var endA = a.count, endB = b.count
        while endA > start, endB > start, a[endA-1] == b[endB-1] { endA -= 1; endB -= 1 }
        guard (1...3).contains(endA-start), (1...3).contains(endB-start) else { return nil }
        let trim = CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines)
        let old = a[start..<endA].joined(separator: " ").trimmingCharacters(in: trim)
        let new = b[start..<endB].joined(separator: " ").trimmingCharacters(in: trim)
        guard old.count >= 2, new.count >= 2, old.count <= 80, new.count <= 80, old != new else { return nil }
        return Correction(original: old, replacement: new)
    }
    static func applyDictionary(_ text: String, entries: [DictionaryEntry]) -> String {
        let input = text.precomposedStringWithCanonicalMapping
        var result = input
        var replacements: [(NSRange, String)] = []
        for entry in entries where entry.enabled && !entry.canonical.isEmpty {
            for alias in entry.aliases.sorted(by: { $0.count > $1.count }) where !alias.isEmpty && alias != entry.canonical {
                let pattern = "(?<![\\p{L}\\p{N}_])" + NSRegularExpression.escapedPattern(for: alias.precomposedStringWithCanonicalMapping) + "(?![\\p{L}\\p{N}_])"
                guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
                for match in regex.matches(in: input, range: NSRange(input.startIndex..., in: input)) {
                    if !replacements.contains(where: { NSIntersectionRange($0.0, match.range).length > 0 }) {
                        replacements.append((match.range, entry.canonical))
                    }
                }
            }
        }
        for (range, replacement) in replacements.sorted(by: { $0.0.location > $1.0.location }) {
            if let r = Range(range, in: result) { result.replaceSubrange(r, with: replacement) }
        }
        return result
    }
    static func redactPCM(_ pcm:Data,startFrame:Int,exclusions:[Exclusion]) -> Data {
        var result=pcm
        let count=pcm.count/2
        for interval in exclusions {
            let lo=max(0,interval.startFrame-startFrame)
            let hi=min(count,(interval.endFrame ?? (startFrame+count))-startFrame)
            if hi>lo { result.replaceSubrange(lo*2..<hi*2,with:repeatElement(UInt8(0),count:(hi-lo)*2)) }
        }
        return result
    }
    static func wav(_ pcm: Data) -> Data {
        var data = Data()
        func string(_ value: String) { data.append(contentsOf: value.utf8) }
        func u16(_ value: UInt16) { var v = value.littleEndian; withUnsafeBytes(of: &v) { data.append(contentsOf: $0) } }
        func u32(_ value: UInt32) { var v = value.littleEndian; withUnsafeBytes(of: &v) { data.append(contentsOf: $0) } }
        string("RIFF"); u32(UInt32(36 + pcm.count)); string("WAVEfmt "); u32(16)
        u16(1); u16(1); u32(16000); u32(32000); u16(2); u16(16)
        string("data"); u32(UInt32(pcm.count)); data.append(pcm)
        return data
    }
    static func safePolish(original: String, edited: String) -> Bool {
        guard !edited.isEmpty, edited.count < original.count * 3 + 30 else { return false }
        let vietnamese=CharacterSet(charactersIn:"ăâđêôơưàảãáạằẳẵắặầẩẫấậèẻẽéẹềểễếệìỉĩíịòỏõóọồổỗốộờởỡớợùủũúụừửữứựỳỷỹýỵ")
        func accentedWords(_ s:String)->Int { s.lowercased().precomposedStringWithCanonicalMapping.split(whereSeparator: \.isWhitespace).filter { $0.unicodeScalars.contains { vietnamese.contains($0) } }.count }
        // A Vietnamese sentence must not silently become an English translation.
        if accentedWords(original)>=2 && accentedWords(edited)==0 { return false }

        let regex = try! NSRegularExpression(pattern: "[0-9]+(?:[.,][0-9]+)*")
        func numbers(_ s: String) -> [String] { regex.matches(in:s, range:NSRange(s.startIndex...,in:s)).map{ (s as NSString).substring(with:$0.range) } }
        if numbers(original) != numbers(edited) { return false }
        // Conservative fallback; semantics still needs real-voice acceptance tests.
        for word in ["không", "chưa", "đừng", "có thể"] where original.lowercased().contains(word) {
            if !edited.lowercased().contains(word) { return false }
        }
        return true
    }
}
struct DictationRecord: Identifiable, Codable {
    var id = UUID()
    var date = Date()
    var original: String
    var edited: String
    var seconds: Double
    var latency: Double
    var application: String
}
struct ASRQualityEvidence:Codable,Equatable {
    var stage:String?
    var start:Double?
    var end:Double?
    var avgLogprob:Double?
    var noSpeech:Double?
    var compression:Double?
}
struct TranscriptSegment: Identifiable, Codable, Equatable {
    var id: String
    var runID: String
    var source: String
    var startFrame: Int
    var endFrame: Int
    var text: String
    var revision: Int = 1
    var isFinal = true
    var quality:String?
    var qualityReason:String?
    var unverifiedText:String?
    var qualityEvidence:[ASRQualityEvidence]?
    var beforeManualEdit:Data?
    var contextChecked:Bool?
    var isUncertain:Bool { quality == "uncertain" }
    var usableForNotes:Bool { isFinal && !isUncertain && quality != "silence" && !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty }
    var time: Double { Double(startFrame) / 16000 }
}
struct EvidenceItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var text: String
    var segmentIDs: [String]
    var owner: String?
    var due: String?
    enum CodingKeys: String, CodingKey { case text, segmentIDs, owner, due }
}
struct MeetingNotes: Codable, Equatable {
    var overview = ""
    var topics: [String] = []
    var points: [EvidenceItem] = []
    var decisions: [EvidenceItem] = []
    var actions: [EvidenceItem] = []
    var questions: [EvidenceItem] = []
    func validated(against segments: [TranscriptSegment]) -> MeetingNotes {
        let ids = Set(segments.filter(\.usableForNotes).map(\.id))
        func valid(_ items: [EvidenceItem]) -> [EvidenceItem] {
            items.compactMap { item in
                var copy = item
                guard !item.segmentIDs.isEmpty,item.segmentIDs.allSatisfy({ids.contains($0)}) else { return nil }
                copy.segmentIDs = item.segmentIDs
                return copy.segmentIDs.isEmpty ? nil : copy
            }
        }
        var result = self
        result.points = valid(points); result.decisions = valid(decisions); result.actions = valid(actions); result.questions = valid(questions)
        if result.points.isEmpty && result.decisions.isEmpty && result.actions.isEmpty && result.questions.isEmpty { result.overview="" }
        return result
    }
}
extension MeetingNotes {
    enum CodingKeys:String,CodingKey { case overview,topics,points,decisions,actions,questions }
    init(from decoder:Decoder) throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        overview=try c.decodeIfPresent(String.self,forKey:.overview) ?? ""
        topics=try c.decodeIfPresent([String].self,forKey:.topics) ?? []
        points=try c.decodeIfPresent([EvidenceItem].self,forKey:.points) ?? []
        decisions=try c.decodeIfPresent([EvidenceItem].self,forKey:.decisions) ?? []
        actions=try c.decodeIfPresent([EvidenceItem].self,forKey:.actions) ?? []
        questions=try c.decodeIfPresent([EvidenceItem].self,forKey:.questions) ?? []
    }
}
struct Exclusion: Codable, Equatable { var startFrame: Int; var endFrame: Int? }
struct AudioChunk: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var source: String
    var startFrame: Int
    var frameCount: Int
    var filename: String
}
struct TranscriptionRun: Identifiable, Codable {
    var id = UUID().uuidString
    var model: String
    var gatewayURL: String
    var gatewayInstance: String
    var vocabulary = ""
    var language = "auto"
    var textModel = "qwen3.5:9b"
    var date = Date()
    var state = "active"
    var completedChunks: [String] = []
    var segments: [TranscriptSegment] = []
    var notes = MeetingNotes()
    var notesThroughFrame = 0
    var notesSegmentKeys:[String] = []
    var noteBlocks:[MeetingNoteBlock] = []
    var translations:[String:MeetingTranslation] = [:]
}
extension TranscriptionRun {
    enum CodingKeys:String,CodingKey { case id,model,gatewayURL,gatewayInstance,vocabulary,language,textModel,date,state,completedChunks,segments,notes,notesThroughFrame,notesSegmentKeys,noteBlocks,translations }
    init(from decoder:Decoder) throws {
        let c=try decoder.container(keyedBy:CodingKeys.self)
        id=try c.decode(String.self,forKey:.id); model=try c.decode(String.self,forKey:.model)
        gatewayURL=try c.decode(String.self,forKey:.gatewayURL); gatewayInstance=try c.decode(String.self,forKey:.gatewayInstance)
        language=try c.decodeIfPresent(String.self,forKey:.language) ?? "auto"
        vocabulary=try c.decodeIfPresent(String.self,forKey:.vocabulary) ?? ""
        textModel=try c.decodeIfPresent(String.self,forKey:.textModel) ?? "qwen3.5:9b"
        date=try c.decode(Date.self,forKey:.date); state=try c.decode(String.self,forKey:.state)
        completedChunks=try c.decode([String].self,forKey:.completedChunks); segments=try c.decode([TranscriptSegment].self,forKey:.segments)
        notes=try c.decode(MeetingNotes.self,forKey:.notes); notesThroughFrame=try c.decodeIfPresent(Int.self,forKey:.notesThroughFrame) ?? 0
        notesSegmentKeys=try c.decodeIfPresent([String].self,forKey:.notesSegmentKeys) ?? []
        noteBlocks=try c.decodeIfPresent([MeetingNoteBlock].self,forKey:.noteBlocks) ?? []
        translations=try c.decodeIfPresent([String:MeetingTranslation].self,forKey:.translations) ?? [:]
    }
}
struct MicrophoneChange:Codable { var frame:Int; var deviceUID:String }
struct MeetingRecord: Identifiable, Codable {
    var id = UUID().uuidString
    var date = Date()
    var endedAt: Date?
    var title = "Cuộc họp mới"
    var state = "recording"
    var durationFrames = 0
    var sources: [String] = []
    var microphoneUID:String?
    var systemApplication:String?
    var microphoneChanges:[MicrophoneChange]?
    var exclusions: [Exclusion] = []
    var chunks: [AudioChunk] = []
    var runs: [TranscriptionRun] = []
    var activeRunID = ""
    var manualNotes = ""
    var activeRun: TranscriptionRun? { runs.first { $0.id == activeRunID } }
    var markdown: String {
        let run = activeRun
        var result = "# \(title)\n\n\(run?.effectiveNotes.overview ?? "")\n"
        for (heading, items) in [("Ý chính",run?.effectiveNotes.points ?? []),("Quyết định",run?.effectiveNotes.decisions ?? []),("Việc cần làm",run?.effectiveNotes.actions ?? []),("Câu hỏi",run?.effectiveNotes.questions ?? [])] {
            result += "\n## \(heading)\n" + items.map { "- \($0.text) [\($0.segmentIDs.joined(separator:", "))]" }.joined(separator:"\n") + "\n"
        }
        result += "\n## Ghi chú của bạn\n\(manualNotes)\n\n## Transcript\n"
        for s in run?.segments.sorted(by: { $0.startFrame < $1.startFrame }) ?? [] {
            if s.isUncertain {
                result += "[\(Int(s.time)/60):\(String(format:"%02d",Int(s.time)%60))] \(s.source): [Đoạn âm thanh chưa xác nhận; cần nghe lại]\n"
                continue
            }
            result += "[\(Int(s.time)/60):\(String(format:"%02d",Int(s.time)%60))] \(s.source): \(s.text)\n"
            if let translated=run?.translation(for:s) { result += "Tiếng Việt: \(translated)\n" }
        }
        return result
    }
}
final class LocalStore {
    let root: URL
    init(root: URL? = nil) {
        self.root = root ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("LoiCommunity")
        try? FileManager.default.createDirectory(at:self.root,withIntermediateDirectories:true)
        try? FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:self.root.path)
    }
    func load<T: Decodable>(_ type:T.Type,_ name:String) -> T? {
        guard let data = try? Data(contentsOf:root.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(type,from:data)
    }
    func save<T: Encodable>(_ value:T,_ name:String) throws {
        let data = try JSONEncoder().encode(value)
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
        try data.write(to:url,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
    }
    func recordingURL(_ id:String) -> URL { root.appendingPathComponent("recordings/"+id) }
}
