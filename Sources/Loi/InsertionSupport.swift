import Foundation

enum InsertionText {
    static func canonical(_ text:String)->String {
        text.replacingOccurrences(of:"\u{00a0}",with:" ").replacingOccurrences(of:"\r\n",with:"\n")
    }
    static func expected(before:String,range:CFRange,text:String)->String? {
        let ns=before as NSString
        guard range.location>=0,range.length>=0,range.location<=ns.length,range.length<=ns.length-range.location else { return nil }
        return ns.replacingCharacters(in:NSRange(location:range.location,length:range.length),with:text)
    }
    static func confirmed(before:String?,range:CFRange?,after:String?,text:String)->Bool {
        guard let after,!text.isEmpty else { return false }
        let normalized=canonical(after)
        guard before.map({canonical($0) != normalized}) ?? true else { return false }
        if let before,let range {
            guard let expected=expected(before:before,range:range,text:text) else { return false }
            return normalized == canonical(expected)
        }
        return normalized.contains(canonical(text))
    }
}
