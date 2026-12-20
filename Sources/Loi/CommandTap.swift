import AppKit
import Carbon

/// Missing preference in older configuration files migrates to Right Command.
enum DictationTrigger:String,Codable,CaseIterable,Identifiable {
    case rightCommand,leftCommand,contextMenu,rightCommandAndMenu,customShortcut
    var id:String { rawValue }
    var title:String {
        switch self {
        case .rightCommand:return "Right Command (⌘ phải)"
        case .leftCommand:return "Left Command (⌘ trái)"
        case .rightCommandAndMenu:return "Right Command hoặc Menu (G515)"
        case .contextMenu:return "Menu (G515)"
        case .customShortcut:return "Tổ hợp phím tùy chỉnh"
        }
    }
    var keyCode:UInt16? {
        switch self { case .rightCommand,.rightCommandAndMenu:return 54; case .leftCommand:return 55; case .contextMenu,.customShortcut:return nil }
    }
}

/// Pure gesture recognizer. Keeps only key codes/flags/times, never typed characters.
struct CommandTapRecognizer {
    enum Input { case flags(key:UInt16,command:Bool,otherModifier:Bool,time:Double), activity }
    var targetKey:UInt16=54
    private var down:Set<UInt16>=[]
    private var began:Double?
    init(targetKey:UInt16=54) { self.targetKey=targetKey }
    mutating func reset() { down=[]; began=nil }
    mutating func receive(_ input:Input)->Bool {
        switch input {
        case .activity:
            began=nil
        case let .flags(key,command,other,time):
            guard key == 54 || key == 55 else { began=nil; return false }
            if !command {
                let trigger=key == targetKey && down == [targetKey] && !other && began.map { time >= $0 && time-$0 <= 0.8 } == true
                reset(); return trigger
            }
            if down.contains(key) { down.remove(key); began=nil }
            else {
                down.insert(key)
                began=key == targetKey && down.count == 1 && !other ? time:nil
            }
        }
        return false
    }
}

/// Passive monitors leave native shortcuts untouched; global key monitoring requires AX trust.
@MainActor final class CommandTapMonitor {
    private var local:Any?
    private var global:Any?
    private var recognizer=CommandTapRecognizer()
    private var dual=false
    private var gesture=ShiftTranslationGesture()
    var onTranslate:(()->Void)?
    private func reset() { recognizer.reset(); gesture.cancel() }
    private var blocked:Bool {
        IsSecureEventInputEnabled() || (NSApp.keyWindow?.firstResponder as? RecorderButton)?.recording == true
    }
    private func finish(_ key:ShiftTranslationGesture.Key,time:Double) {
        switch gesture.release(key,time:time) {
        case .translate: onTranslate?()
        case .dictate: onTap?(time)
        case nil: break
        }
    }
    func menu(pressed:Bool,shifted:Bool,time:Double) {
        guard dual,!blocked else { reset(); return }
        if pressed {
            guard !shifted || (CGEventSource.keyState(.combinedSessionState,key:60) && !CGEventSource.keyState(.combinedSessionState,key:56)) else { reset(); return }
            gesture.press(.menu,shifted:shifted,time:time)
        } else { finish(.menu,time:time) }
    }
    private var enabled=false
    private var target:UInt16?
    private var trusted=false
    private var observers:[NSObjectProtocol]=[]
    var onTap:((Double)->Void)?
    var hasAccessibilityPermission:Bool { trusted }
    var isGloballyReady:Bool { enabled && trusted && global != nil }
    init() {
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didActivateApplicationNotification,object:nil,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reset() }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.willSleepNotification,object:nil,queue:.main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reset() }
        })
    }
    func configure(_ trigger:DictationTrigger) {
        let next=trigger.keyCode
        let permission=AXIsProcessTrusted()
        guard dual != (trigger == .rightCommandAndMenu) || next != target || permission != trusted || (next != nil && (local == nil || (permission && global == nil))) else { return }
        stop()
        dual=trigger == .rightCommandAndMenu; target=next; trusted=permission
        guard let next else { return }
        enabled=true; recognizer=CommandTapRecognizer(targetKey:next)
        let mask:NSEvent.EventTypeMask=[.flagsChanged,.keyDown,.keyUp,.leftMouseDown,.rightMouseDown,.otherMouseDown,.scrollWheel]
        local=NSEvent.addLocalMonitorForEvents(matching:mask) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }; return event
        }
        if permission {
            global=NSEvent.addGlobalMonitorForEvents(matching:mask) { [weak self] event in
                MainActor.assumeIsolated { self?.handle(event) }
            }
        }
    }
    private func handle(_ event:NSEvent) {
        guard enabled else { return }
        guard !blocked else { reset(); return }
        if dual {
            // Carbon owns Menu. The passive monitor supplies only modifiers and cancellation.
            if (event.type == .keyDown || event.type == .keyUp),event.keyCode == kVK_ContextualMenu { return }
            let flags=event.modifierFlags
            guard event.type == .flagsChanged,flags.intersection([.option,.control,.function]).isEmpty,
                  flags.rawValue & UInt(NX_DEVICELSHIFTKEYMASK | NX_DEVICELCMDKEYMASK) == 0 else { reset(); return }
            switch event.keyCode {
            case 60:
                if flags.contains(.shift) { gesture.rightShiftDown() }
            case 54:
                if flags.contains(.command) {
                    guard !flags.contains(.shift) || event.modifierFlags.rawValue & UInt(NX_DEVICERSHIFTKEYMASK) != 0 else { reset(); return }
                    gesture.press(.command,shifted:flags.contains(.shift),time:event.timestamp)
                } else { finish(.command,time:event.timestamp) }
            default: reset()
            }
            return
        }
        let triggered:Bool
        if event.type == .flagsChanged {
            let others=event.modifierFlags.intersection([.shift,.control,.option,.function])
            triggered=recognizer.receive(.flags(key:event.keyCode,command:event.modifierFlags.contains(.command),otherModifier:!others.isEmpty,time:event.timestamp))
        } else { triggered=recognizer.receive(.activity) }
        if triggered { onTap?(event.timestamp) }
    }
    func stop() {
        if let local { NSEvent.removeMonitor(local) }
        if let global { NSEvent.removeMonitor(global) }
        local=nil; global=nil; enabled=false; reset()
    }
    deinit {
        if let local { NSEvent.removeMonitor(local) }; if let global { NSEvent.removeMonitor(global) }
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }
}
