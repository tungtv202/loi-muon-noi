import AppKit

/// Opt-in delivery regression check. Operates only on a disposable field containing this marker.
/// CUA drives the field and menu; this calls the same delivery code as dictation without a mic.
@MainActor final class DeliveryCheck:NSObject {
    private static var active:DeliveryCheck?
    private var action:(()->Void)?
    private var previewAction:(()->Void)?
    @objc private func preview() { previewAction?() }
    @objc private func start() {
        Task { @MainActor in
            try? await Task.sleep(nanoseconds:5_000_000_000)
            action?()
        }
    }
    static let marker="Loi insertion check: "
    static let phrase="Lời tự chèn đúng ô."
    static func configure(state:AppState,reportPath:String,correction:Bool = false) {
        let marker=correction ? "Loi dictionary check: ":Self.marker
        let phrase=correction ? "Mình dùng tai lịt hôm nay.":Self.phrase
        state.error="Kiểm tra chèn chữ: chọn menu Lời → Kiểm tra chèn sau 5 giây, rồi đặt con trỏ trong ô thử ‘\(marker)’. Không mở microphone."
        let check=DeliveryCheck(); active=check
        let item=NSMenuItem(title:"Kiểm tra chèn sau 5 giây",action:#selector(start),keyEquivalent:"")
        item.target=check; NSApp.mainMenu?.items.first?.submenu?.addItem(item)
        if correction {
            let preview=NSMenuItem(title:"Xem thử gợi ý từ điển",action:#selector(preview),keyEquivalent:"")
            preview.target=check; NSApp.mainMenu?.items.first?.submenu?.addItem(preview)
            check.previewAction={ [weak state] in
                state?.pendingCorrection=Correction(original:"tai lịt",replacement:"Tailwind")
            }
        }
        check.action={ [weak state] in
            guard let state,state.phase == "idle" else { return }
            guard let app=NSWorkspace.shared.frontmostApplication else { return }
            let focused=InsertionService.focused(app)
            guard let element=focused,let initialValue=InsertionService.textValue(element),
                  initialValue.trimmingCharacters(in:.whitespacesAndNewlines) == marker.trimmingCharacters(in:.whitespacesAndNewlines) else {
                state.error="Ô thử chưa sẵn sàng: app=\(app.localizedName ?? "?"); AX=\(InsertionService.trusted); focused=\(focused != nil); length=\(focused.flatMap { InsertionService.attribute($0,kAXValueAttribute) as? String }?.utf16.count ?? -1)."; return
            }
            let selection=InsertionService.selection(element)
            state.insertion.capture(); state.phase="editing"; state.liveText=phrase; state.showHUD?()
            let initialHistory=state.history.count
            Task { @MainActor in
                let output=await DictationFinalizer.finish(original:phrase,entries:state.dictionary,polish:true,automatically:true,
                    rewrite:{ _ in
                        try await Task.sleep(nanoseconds:700_000_000)
                        return "A deliberately rejected translation."
                    },verify:{ _,_ in false },insert:{ await state.insertion.insert($0) })
                state.result=output.text; state.liveText=output.text; state.error=output.notice
                state.delivery=output.inserted ? "Đã chèn vào \(state.insertion.targetName)":"Không chèn được vào ô thử."
                state.phase="idle"
                try? await Task.sleep(nanoseconds:1_800_000_000)
                let value=InsertionService.textValue(InsertionService.focused(app) ?? element)
                let expected=selection.flatMap { InsertionText.expected(before:initialValue,range:$0,text:output.text) }
                let matches=expected.flatMap { wanted in value.map { InsertionText.canonical($0) == InsertionText.canonical(wanted) } } ?? false
                let report:[String:Any]=["inserted":output.inserted,"targetMatchesExpected":matches,
                    "usedOriginalAfterRejectedEdit":output.text == TextTools.applyDictionary(phrase,entries:state.dictionary) && !output.notice.isEmpty,
                    "dictionaryApplied":output.text != phrase,
                    "historyUnchanged":state.history.count == initialHistory,"captureMicrophoneUID":state.capture.activeMicUID,
                    "accessibilityGranted":InsertionService.trusted]
                let url=URL(fileURLWithPath:reportPath)
                try? JSONSerialization.data(withJSONObject:report,options:.sortedKeys).write(to:url,options:.atomic)
                try? FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
            }
        }
    }
}
