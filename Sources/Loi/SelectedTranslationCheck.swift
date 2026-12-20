import AppKit

/// Explicit developer check restricted to a disposable marked editor. Uses the production flow.
@MainActor final class SelectedTranslationCheck:NSObject {
    private static var active:SelectedTranslationCheck?
    private var action:(()->Void)?
    @objc private func start() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds:5_000_000_000)
            action?()
        }
    }
    static func configure(_ state:AppState,report:URL) {
        let check=SelectedTranslationCheck(); active=check
        let menu=NSMenuItem(title:"Kiểm tra dịch vùng chọn sau 5 giây",action:#selector(start),keyEquivalent:"")
        menu.target=check; NSApp.mainMenu?.items.first?.submenu?.addItem(menu)
        check.action={ [weak state] in
            let front=NSWorkspace.shared.frontmostApplication
            guard let state,state.phase == "idle",let app=NSWorkspace.shared.frontmostApplication,
                  let element=InsertionService.focused(app),let before=InsertionService.textValue(element),
                  before.hasPrefix("LOI TRANSLATION TEST | "),let range=InsertionService.selection(element),range.length>0 else {
                state?.error="Ô thử cần bắt đầu bằng LOI TRANSLATION TEST | và có vùng chọn."
                let values:[String:Any]=["captured":false,"frontmostApplication":front?.bundleIdentifier ?? "none","accessibilityGranted":InsertionService.trusted]
                try? JSONSerialization.data(withJSONObject:values,options:[.prettyPrinted,.sortedKeys]).write(to:report,options:.atomic)
                return
            }
            let initialHistory=state.history.count
            state.onSelectionTranslationCompleted={ text,inserted,copied in
                let after=InsertionService.textValue(element) ?? ""
                let expected=InsertionText.expected(before:before,range:range,text:text)
                let values:[String:Any]=["inserted":inserted,"copied":copied,"translation":text,
                    "matchesExpected":expected.map{InsertionText.canonical($0)==InsertionText.canonical(after)} ?? false,
                    "historyUnchanged":state.history.count == initialHistory,"microphoneUID":state.capture.activeMicUID,
                    "targetApplication":app.bundleIdentifier ?? ""]
                try? JSONSerialization.data(withJSONObject:values,options:[.prettyPrinted,.sortedKeys]).write(to:report,options:.atomic)
                try? FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:report.path)
                state.onSelectionTranslationCompleted=nil
            }
            state.translateSelectedText()
        }
    }
}
