import Foundation

/// Editing may replace the recognized text, but cannot disable the user's delivery preference.
struct DictationFinalizer {
    var text:String
    var notice:String
    var inserted:Bool
    var copied=false

    @MainActor static func finish(original:String,entries:[DictionaryEntry],polish:Bool,automatically:Bool,
                                 rewrite:(String) async throws -> String,
                                 verify:(String,String) async throws -> Bool,
                                 insert:(String) async -> Bool,
                                 fallbackCopy:((String)->Bool)? = nil,
                                 completed:(()->Void)? = nil) async -> Self {
        var text=TextTools.applyDictionary(original,entries:entries),notice=""
        if polish {
            do {
                let edited=try await rewrite(text)
                let structureSafe=TextTools.safePolish(original:text,edited:edited)
                let meaningSafe=structureSafe ? (edited == text ? true:try await verify(text,edited)):false
                if meaningSafe { text=edited }
                else { notice="Bản biên tập chưa chắc giữ đúng ý; đã dùng lời nhận dạng gốc." }
            } catch { notice="Biên tập chưa thành công; đã dùng lời nhận dạng gốc." }
        }
        guard !Task.isCancelled else { return Self(text:text,notice:notice,inserted:false) }
        let inserted=automatically ? await insert(text):false
        guard !Task.isCancelled else { return Self(text:text,notice:notice,inserted:inserted) }
        let copied = !inserted && (fallbackCopy?(text) ?? false)
        completed?()
        return Self(text:text,notice:notice,inserted:inserted,copied:copied)
    }
}
