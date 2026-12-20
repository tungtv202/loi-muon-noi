import AppKit
import Carbon
import ApplicationServices
import ServiceManagement

@MainActor final class HotkeyManager {
    private var refs:[Int:EventHotKeyRef]=[:]
    private var installed:[Shortcut]=[]
    private var installedTranslation:Shortcut?
    private var escape:EventHotKeyRef?
    private var handler:EventHandlerRef?
    var onAction:((Int,Bool,Double)->Void)?
    private var toggleHeld=false
    private var shiftedMenuHeld=false
    var toggleRegistered:Bool { refs[2] != nil }
    var translationRegistered:Bool { refs[4] != nil }
    init() {
        var types=[EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyPressed)),EventTypeSpec(eventClass:OSType(kEventClassKeyboard),eventKind:UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _,event,context in
            guard let event,let context else { return OSStatus(eventNotHandledErr) }
            var id=EventHotKeyID()
            GetEventParameter(event,EventParamName(kEventParamDirectObject),EventParamType(typeEventHotKeyID),nil,MemoryLayout<EventHotKeyID>.size,nil,&id)
            let manager=Unmanaged<HotkeyManager>.fromOpaque(context).takeUnretainedValue()
            let pressed=GetEventKind(event) == UInt32(kEventHotKeyPressed),time=GetEventTime(event)
            Task { @MainActor in
                if id.id == 2 {
                    guard manager.toggleHeld != pressed else { return }
                    manager.toggleHeld=pressed
                }
                if id.id == 5 {
                    guard manager.shiftedMenuHeld != pressed else { return }
                    manager.shiftedMenuHeld=pressed
                }
                manager.onAction?(Int(id.id),pressed,time)
            }
            return noErr
        },2,&types,Unmanaged.passUnretained(self).toOpaque(),&handler)
    }
    func register(_ bindings:[Shortcut],customToggle:Bool = true,translation:Shortcut = .translationDefault,dual:Bool=false) throws {
        guard bindings.count == 3,Set((bindings+[translation]).map { "\($0.key):\($0.modifiers)" }).count == 4 else { throw APIError.message("Các phím tắt phải khác nhau.") }
        let shiftedMenu=Shortcut(key:Shortcut.menuKey.key,modifiers:UInt32(shiftKey),label:"⇧ Menu")
        var extra=[(4,translation)]
        if dual { extra.append((5,shiftedMenu)) }
        var new:[Int:EventHotKeyRef]=[:]
        for (index,binding) in bindings.enumerated().map({($0.offset,$0.element)})+extra where index != 2 || customToggle {
            if installed.indices.contains(index),installed[index] == binding,refs[index] != nil { continue }
            if index == 5,refs[5] != nil { continue }
            if index == 4,installedTranslation == binding,refs[index] != nil { continue }
            var ref:EventHotKeyRef?
            let status=RegisterEventHotKey(binding.key,binding.modifiers,EventHotKeyID(signature:0x4C4F4931,id:UInt32(index)),GetApplicationEventTarget(),OptionBits(kEventHotKeyExclusive),&ref)
            guard status == noErr,let ref else {
                new.values.forEach { UnregisterEventHotKey($0) }
                throw APIError.message("Phím \(binding.label) đang bị chiếm hoặc không hợp lệ. Giữ cấu hình cũ.")
            }
            new[index]=ref
        }
        for (index,ref) in new { if let old=refs[index] { UnregisterEventHotKey(old) }; refs[index]=ref }
        if !dual,let ref=refs.removeValue(forKey:5) { UnregisterEventHotKey(ref); shiftedMenuHeld=false }
        if !customToggle,let ref=refs.removeValue(forKey:2) { UnregisterEventHotKey(ref) }
        if new[2] != nil || !customToggle { toggleHeld=false }
        installed=bindings
        installedTranslation=translation
    }
    func enableEscape(_ value:Bool) {
        if value,escape == nil {
            RegisterEventHotKey(53,0,EventHotKeyID(signature:0x4C4F4931,id:3),GetApplicationEventTarget(),0,&escape)
        } else if !value,let escape { UnregisterEventHotKey(escape); self.escape=nil }
    }
    deinit { refs.values.forEach { UnregisterEventHotKey($0) }; if let handler { RemoveEventHandler(handler) } }
}

@MainActor final class InsertionService {
    struct Target {
        var app:NSRunningApplication
        var element:AXUIElement
        var selection:CFRange?
        var before:String?
    }
    private var target:Target?
    private var candidate:NSRunningApplication?
    private var observer:Timer?
    private var activityMonitor:Any?
    private var interacted=false
    private var capturedAt=0.0
    private var stopShortcut:Shortcut?
    private var selectionOnly=false
    private(set) var selectedSource:String?
    private var selectionWritable=false
    private var deliveryEpoch=UUID()
    private var pasteTransaction:PasteTransaction?
    private var capturedClipboardCount=NSPasteboard.general.changeCount
    private var trace:[String:String]=[:]
    private(set) var failureMessage=""
    var hasCapturedTarget:Bool { target != nil }
    var onCorrection:((Correction?)->Void)?
    var targetName:String { target?.app.localizedName ?? candidate?.localizedName ?? "Ứng dụng đích" }
    static var trusted:Bool { AXIsProcessTrusted() }
    static func requestPermission() { _ = AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary) }
    static func attribute(_ element:AXUIElement,_ name:String) -> CFTypeRef? {
        var value:CFTypeRef?; guard AXUIElementCopyAttributeValue(element,name as CFString,&value) == .success else { return nil }; return value
    }
    static func textValue(_ element:AXUIElement)->String? {
        let value=attribute(element,kAXValueAttribute)
        if let text=(value as? String) ?? (value as? NSAttributedString)?.string { return text }
        // Some Electron contenteditables (including Zalo) expose text only as child nodes.
        // Stay inside the focused editor; never collect text from the conversation/window.
        guard ["AXTextArea","AXTextField","AXComboBox"].contains(attribute(element,kAXRoleAttribute) as? String ?? "") else { return nil }
        let placeholder=attribute(element,"AXPlaceholderValue") as? String
        var budget=64
        func read(_ node:AXUIElement,_ depth:Int)->String? {
            guard depth<5,budget>0 else { return nil }; budget -= 1
            let role=attribute(node,kAXRoleAttribute) as? String ?? ""
            if role == "AXStaticText" {
                return (attribute(node,kAXValueAttribute) as? String) ?? (attribute(node,kAXDescriptionAttribute) as? String)
            }
            guard let children=attribute(node,kAXChildrenAttribute) as? [AXUIElement] else { return nil }
            let parts=children.prefix(64).compactMap { read($0,depth+1) }
            return parts.isEmpty ? nil:parts.joined()
        }
        guard let text=read(element,0) else { return nil }
        return text == placeholder ? "":text
    }
    static func selection(_ element:AXUIElement) -> CFRange? {
        guard let ref=attribute(element,kAXSelectedTextRangeAttribute),CFGetTypeID(ref) == AXValueGetTypeID() else { return nil }
        var range=CFRange(); guard AXValueGetValue(unsafeBitCast(ref,to:AXValue.self),.cfRange,&range) else { return nil }; return range
    }
    static func focused(_ app:NSRunningApplication) -> AXUIElement? {
        let system=AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(system,0.3)
        let root=AXUIElementCreateSystemWide()
        var result:AXUIElement?
        if let value=attribute(root,kAXFocusedUIElementAttribute),CFGetTypeID(value) == AXUIElementGetTypeID() {
            let element=unsafeBitCast(value,to:AXUIElement.self)
            var pid:pid_t=0
            if AXUIElementGetPid(element,&pid) == .success,pid == app.processIdentifier { result=element }
        }
        if result == nil,let value=attribute(system,kAXFocusedUIElementAttribute),CFGetTypeID(value) == AXUIElementGetTypeID() { result=unsafeBitCast(value,to:AXUIElement.self) }
        // Embedded editors can expose their focus through a focused web area/group.
        for _ in 0..<4 {
            guard let element=result,let value=attribute(element,kAXFocusedUIElementAttribute),CFGetTypeID(value) == AXUIElementGetTypeID() else { break }
            let nested=unsafeBitCast(value,to:AXUIElement.self)
            if CFEqual(nested,element) { break }; result=nested
        }
        return result
    }
    @discardableResult private func fail(_ reason:String,_ message:String)->Bool {
        failureMessage=message; trace["outcome"]=reason; saveTrace(); return false
    }
    private func saveTrace() {
        // Metadata only: never save field contents, clipboard, audio, or pressed characters.
        let directory=LocalStore().root.appendingPathComponent("diagnostics")
        try? FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let url=directory.appendingPathComponent("last-delivery.json")
        if let data=try? JSONEncoder().encode(trace) {
            try? data.write(to:url,options:.atomic)
            try? FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
        }
    }
    func capture(allowing shortcut:Shortcut? = nil,selectedTextOnly:Bool = false) {
        cancelDelivery()
        capturedClipboardCount=NSPasteboard.general.changeCount
        selectionOnly=selectedTextOnly; selectedSource=nil; selectionWritable=false
        observer?.invalidate(); stopActivityMonitor(); target=nil; interacted=false; stopShortcut=shortcut
        candidate=NSWorkspace.shared.frontmostApplication; capturedAt=ProcessInfo.processInfo.systemUptime
        trace=["time":ISO8601DateFormatter().string(from:Date()),"app":candidate?.bundleIdentifier ?? "none","stage":"capture"]
        attemptCapture()
    }
    func retryCaptureIfNeeded() async {
        guard target == nil,Self.trusted,candidate?.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        try? await Task.sleep(nanoseconds:150_000_000)
        guard !Task.isCancelled else { return }
        attemptCapture()
    }
    private func attemptCapture() {
        guard Self.trusted else { _ = fail("permission","Lời chưa nhận được quyền chèn chữ."); return }
        guard let app=candidate,app.bundleIdentifier != Bundle.main.bundleIdentifier else { _ = fail("own-app","Hãy đặt con trỏ trong ô cần nhập ở ứng dụng khác rồi bấm phím nói."); return }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { _ = fail("app-changed","Ứng dụng đích đã thay đổi; kết quả được giữ lại."); return }
        // Chromium/Electron may not publish its focused editor until an AX client enables its tree.
        let system=AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(system,0.3)
        AXUIElementSetAttributeValue(system,"AXManualAccessibility" as CFString,kCFBooleanTrue)
        AXUIElementSetAttributeValue(system,"AXEnhancedUserInterface" as CFString,kCFBooleanTrue)
        guard let element=Self.focused(app) else { _ = fail("focus-unavailable","Không lấy được ô nhập của \(app.localizedName ?? "ứng dụng đích")."); return }
        let subrole=Self.attribute(element,kAXSubroleAttribute) as? String ?? ""
        let role=Self.attribute(element,kAXRoleAttribute) as? String ?? ""
        trace["role"]=role
        guard !subrole.localizedCaseInsensitiveContains("secure"),(Self.attribute(element,"AXProtectedContent") as? Bool) != true else { _ = fail("secure-field","Không chèn giọng nói vào ô mật khẩu."); return }
        var settable=DarwinBoolean(false)
        AXUIElementIsAttributeSettable(element,kAXSelectedTextAttribute as CFString,&settable)
        let editor=["AXTextField","AXTextArea","AXComboBox","AXSearchField"].contains(role) || settable.boolValue || (Self.attribute(element,"AXEditable") as? Bool) == true
        guard editor || selectionOnly else { _ = fail("not-editor","Con trỏ chưa nằm trong ô nhập có thể chỉnh sửa."); return }
        let range=Self.selection(element)
        let before=Self.textValue(element)
        if selectionOnly {
            let selected=Self.attribute(element,kAXSelectedTextAttribute) as? String
            guard let source=SelectedTranslationText.source(selected:selected,value:before,range:range) else {
                _ = fail("no-selection","Bôi đen đoạn cần dịch (tối đa 8.000 ký tự), rồi bấm phím dịch."); return
            }
            selectedSource=source
            var valueSettable=DarwinBoolean(false)
            AXUIElementIsAttributeSettable(element,kAXValueAttribute as CFString,&valueSettable)
            selectionWritable=editor && (settable.boolValue || valueSettable.boolValue || (Self.attribute(element,"AXEditable") as? Bool) == true) && (range?.length ?? 0)>0 && before != nil
        }
        target=Target(app:app,element:element,selection:range,before:before)
        failureMessage=""; trace["selection"]=range == nil ? "unavailable":"available"; trace["outcome"]="captured"; saveTrace()
        activityMonitor=NSEvent.addGlobalMonitorForEvents(matching:[.keyDown,.leftMouseDown,.rightMouseDown,.otherMouseDown]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self,event.timestamp>self.capturedAt+0.01 else { return }
                if event.type == .keyDown,let shortcut=self.stopShortcut,event.keyCode == shortcut.key {
                    var flags:UInt32=0
                    if event.modifierFlags.contains(.command) { flags |= 0x100 }
                    if event.modifierFlags.contains(.shift) { flags |= 0x200 }
                    if event.modifierFlags.contains(.option) { flags |= 0x800 }
                    if event.modifierFlags.contains(.control) { flags |= 0x1000 }
                    if flags == shortcut.modifiers { return }
                }
                self.interacted=true
            }
        }
    }
    private func stopActivityMonitor() {
        if let activityMonitor { NSEvent.removeMonitor(activityMonitor) }; activityMonitor=nil
    }
    func insert(_ text:String) async -> Bool {
        guard !Task.isCancelled else { return false }
        let epoch=deliveryEpoch
        defer { if deliveryEpoch == epoch { stopActivityMonitor() } }
        trace["stage"]="insert"
        guard let target else { saveTrace(); return false }
        if selectionOnly {
            guard selectionWritable,let source=selectedSource,let before=target.before,let range=target.selection,
                  SelectedTranslationText.source(selected:nil,value:before,range:range) == source else { return fail("selection-read-only","Vùng chọn không hỗ trợ thay thế; bản dịch được sao chép.") }
            guard !interacted else { return fail("selection-interacted","Bạn đã thao tác sau khi chọn; bản dịch được sao chép.") }
        }
        guard !target.app.isTerminated,NSWorkspace.shared.frontmostApplication?.processIdentifier == target.app.processIdentifier else { return fail("app-changed","Ứng dụng đích đã thay đổi; kết quả được giữ lại.") }
        guard let current=Self.focused(target.app),CFEqual(current,target.element) else { return fail("field-changed","Ô nhập đã thay đổi; kết quả được giữ lại.") }
        if let initial=target.selection {
            guard let now=Self.selection(current),now.location == initial.location,now.length == initial.length else { return fail("caret-changed","Vị trí con trỏ đã thay đổi; kết quả được giữ lại.") }
        } else if interacted { return fail("input-changed","Bạn đã thao tác ở ô nhập khác; kết quả được giữ lại.") }
        if let before=target.before,Self.textValue(current).map(InsertionText.canonical) != InsertionText.canonical(before) { return fail("content-changed","Nội dung ô nhập đã thay đổi; kết quả được giữ lại.") }
        let pasteKey=PasteKeycode.current()
        guard let source=CGEventSource(stateID:.privateState),let down=CGEvent(keyboardEventSource:source,virtualKey:pasteKey,keyDown:true),let up=CGEvent(keyboardEventSource:source,virtualKey:pasteKey,keyDown:false) else { return fail("event-unavailable","Không gửi được lệnh chèn chữ.") }
        // Real paste events also update web/React editors; AXSetSelectedText may only alter their view.
        let transaction=PasteTransaction(text:text)
        pasteTransaction=transaction
        stopActivityMonitor()
        down.flags = .maskCommand; up.flags = .maskCommand
        var verifiedElement=current,verifiedValue:String?
        let outcome=await transaction.deliver(inject:{
            guard self.deliveryEpoch == epoch,!Task.isCancelled else { return false }
            down.post(tap:.cghidEventTap); up.post(tap:.cghidEventTap)
            return true
        },verify:{
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.app.processIdentifier else { return .targetChanged }
            // Contenteditable can replace its AX node after a paste (Zalo does this).
            // Only inspect the new focus for verification; never send a second paste.
            let refreshed=Self.focused(target.app) ?? current
            let after=Self.textValue(refreshed)
            if InsertionText.confirmed(before:target.before,range:target.selection,after:after,text:text) {
                verifiedElement=refreshed; verifiedValue=after
                return .confirmed
            }
            return .pending
        },isCurrent:{ self.deliveryEpoch == epoch })
        guard deliveryEpoch == epoch,!Task.isCancelled else { return false }
        if outcome == .verified {
            failureMessage=""; trace["outcome"]="verified"; saveTrace()
            var updated=target; updated.element=verifiedElement
            if !selectionOnly { observeCorrection(target:updated,inserted:text,valueAfterInsertion:verifiedValue) }
            return true
        }
        if outcome == .cancelled { return false }
        if outcome == .clipboardChanged { return fail("clipboard-changed","Clipboard vừa thay đổi; kết quả được giữ trong Lời.") }
        if outcome == .targetChanged { return fail("app-changed-after-paste","Chưa xác nhận được chữ trong ô nhập; kết quả vẫn được giữ lại.") }
        return fail("paste-unverified","Chưa xác nhận được chữ trong ô nhập; kiểm tra ô trước khi chèn lại.")
    }
    func copyFallback(_ text:String)->Bool {
        guard !Task.isCancelled else { return false }
        if let pasteTransaction { return pasteTransaction.copyFallback(text) }
        guard NSPasteboard.general.changeCount == capturedClipboardCount else { return false }
        return ClipboardResult.write(text)
    }
    func cancelDelivery() {
        deliveryEpoch=UUID(); pasteTransaction?.cancel(); pasteTransaction=nil
    }
    func stopObservingCorrection() { observer?.invalidate(); observer=nil }
    func discardSelection() { cancelDelivery(); stopActivityMonitor(); target=nil; selectedSource=nil; selectionWritable=false }
    private func observeCorrection(target:Target,inserted:String,valueAfterInsertion:String?) {
        stopObservingCorrection()
        let started=ProcessInfo.processInfo.systemUptime
        guard let valueAfterInsertion,var tracker=CorrectionTracker(inserted:inserted,valueAfterInsertion:valueAfterInsertion,time:started) else { return }
        trace["correction"]="watching"; saveTrace()
        observer=Timer.scheduledTimer(withTimeInterval:0.4,repeats:true) { [weak self] timer in
            Task { @MainActor in
                guard timer.isValid,let self else { timer.invalidate(); return }
                guard ProcessInfo.processInfo.systemUptime-started<60,!target.app.isTerminated else { self.stopObservingCorrection(); return }
                // Never follow typing into a different app/editor or inspect secure content.
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.app.processIdentifier,
                      let focused=Self.focused(target.app),Self.sameCorrectionEditor(target.element,focused),
                      !(Self.attribute(focused,kAXSubroleAttribute) as? String ?? "").localizedCaseInsensitiveContains("secure"),
                      (Self.attribute(focused,"AXProtectedContent") as? Bool) != true,
                      let value=Self.textValue(focused) else { self.stopObservingCorrection(); return }
                switch tracker.observe(value,time:ProcessInfo.processInfo.systemUptime) {
                case .waiting:break
                case .changed:self.onCorrection?(nil)
                case .outOfScope:self.stopObservingCorrection()
                case .suggestion(let correction):self.trace["correction"]="suggested"; self.saveTrace(); self.onCorrection?(correction)
                }
            }
        }
    }
    private static func sameCorrectionEditor(_ a:AXUIElement,_ b:AXUIElement)->Bool {
        if CFEqual(a,b) { return true }
        // Recreated Electron nodes require an explicit stable identifier within the same window.
        guard let id=attribute(a,kAXIdentifierAttribute) as? String,!id.isEmpty,
              id == attribute(b,kAXIdentifierAttribute) as? String,
              let wa=attribute(a,kAXWindowAttribute),let wb=attribute(b,kAXWindowAttribute) else { return false }
        return CFEqual(wa,wb)
    }
}

@MainActor enum LoginItem {
    static var status:String {
        switch SMAppService.mainApp.status {
        case .enabled:return "Đã bật"
        case .requiresApproval:return "Đang chờ phê duyệt trong System Settings"
        case .notRegistered:return "Đã tắt"
        case .notFound:return "Chưa tìm thấy app đã cài"
        @unknown default:return "Không xác định"
        }
    }
    static func set(_ enabled:Bool) throws {
        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}
