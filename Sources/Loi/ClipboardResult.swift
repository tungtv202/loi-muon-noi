import AppKit

@MainActor enum ClipboardResult {
    @discardableResult static func write(_ text:String,to pasteboard:NSPasteboard = .general)->Bool {
        pasteboard.clearContents()
        return pasteboard.setString(text,forType:.string)
    }
}
