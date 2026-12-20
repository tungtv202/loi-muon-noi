import Foundation

/// A bounded snapshot of only the text inserted by Lời inside one editor.
struct CorrectionTracker {
    enum Change { case waiting,changed,suggestion(Correction),outOfScope }
    private let original:String
    private let prefix:String
    private let suffix:String
    private var lastValue:String
    private var changedAt:TimeInterval
    private var emitted:Correction?

    init?(inserted:String,valueAfterInsertion:String,time:TimeInterval) {
        let text=InsertionText.canonical(valueAfterInsertion),spoken=InsertionText.canonical(inserted)
        guard !spoken.isEmpty,spoken.count<=8000,text.count<=64000,
              let range=text.range(of:spoken),text.range(of:spoken,range:range.upperBound..<text.endIndex) == nil else { return nil }
        original=spoken; prefix=String(text[..<range.lowerBound]); suffix=String(text[range.upperBound...])
        lastValue=spoken; changedAt=time
    }
    mutating func observe(_ value:String,time:TimeInterval)->Change {
        let text=InsertionText.canonical(value)
        guard text.count<=64000,text.hasPrefix(prefix),text.hasSuffix(suffix),text.count>=prefix.count+suffix.count else { return .outOfScope }
        let middle=String(text.dropFirst(prefix.count).dropLast(suffix.count))
        if middle != lastValue { lastValue=middle; changedAt=time; emitted=nil; return .changed }
        // Keep observing deletions and incomplete spelling; suggest only after typing settles.
        guard time-changedAt>=1.0,let correction=TextTools.correction(original:original,edited:middle),
              emitted?.original != correction.original || emitted?.replacement != correction.replacement else { return .waiting }
        emitted=correction
        return .suggestion(correction)
    }
}

enum DictionaryLearning {
    static func applying(_ correction:Correction,to entries:[DictionaryEntry])->[DictionaryEntry] {
        var result=entries
        let canonical=correction.replacement.precomposedStringWithCanonicalMapping
        let alias=correction.original.precomposedStringWithCanonicalMapping
        let index=result.firstIndex { $0.canonical.caseInsensitiveCompare(canonical) == .orderedSame }
        // A confirmed correction owns this alias; an older conflicting mapping must not win.
        for i in result.indices where i != index {
            result[i].aliases.removeAll { $0.caseInsensitiveCompare(alias) == .orderedSame }
        }
        if let index {
            result[index].canonical=canonical; result[index].enabled=true
            if !result[index].aliases.contains(where:{$0.caseInsensitiveCompare(alias) == .orderedSame}) { result[index].aliases.append(alias) }
        } else { result.append(DictionaryEntry(canonical:canonical,aliases:[alias])) }
        return result
    }
}
