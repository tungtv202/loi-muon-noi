import AppKit
import SwiftUI
import Combine

final class FloatingPanel:NSPanel {
    override var canBecomeKey:Bool { false }
    override var canBecomeMain:Bool { false }
}
@MainActor final class AppDelegate:NSObject,NSApplicationDelegate,NSWindowDelegate {
    var state:AppState!
    var window:NSWindow!
    var hud:FloatingPanel!
    private var translationPanel:FloatingPanel?
    private var translationTimeout:Task<Void,Never>?
    var limitPanel:FloatingPanel!
    var limitSubscription:AnyCancellable?
    var correctionPanel:FloatingPanel!
    var correctionSubscription:AnyCancellable?
    var correctionDeadline:Task<Void,Never>?
    var item:NSStatusItem!
    var subscription:AnyCancellable?
    var visibilitySubscription:AnyCancellable?
    var dockSubscription:AnyCancellable?
    var readinessSubscription:AnyCancellable?
    var gpuSubscription:AnyCancellable?
    let hudPresentation=HUDPresentation()
    func applicationDidFinishLaunching(_ notification:Notification) {
        NSApp.appearance=NSAppearance(named:.aqua)
        // Set the running Dock icon explicitly: direct launches can retain a generic LS icon.
        if let icon=LoiBrand.appIcon { NSApp.applicationIconImage=icon }
        let arguments=ProcessInfo.processInfo.arguments
        let acousticPath=arguments.firstIndex(of:"--acoustic-check-audio").flatMap { arguments.indices.contains($0+1) ? arguments[$0+1]:nil }
        let acousticReport=arguments.firstIndex(of:"--acoustic-check-report").flatMap { arguments.indices.contains($0+1) ? arguments[$0+1]:nil }
        let replayPath=arguments.firstIndex(of:"--replay-audio").flatMap { arguments.indices.contains($0+1) ? arguments[$0+1]:nil }
        let correctionCheck=arguments.firstIndex(of:"--correction-check-report").flatMap { arguments.indices.contains($0+1) ? arguments[$0+1]:nil }
        let deliveryCheck=correctionCheck ?? arguments.firstIndex(of:"--delivery-check-report").flatMap { arguments.indices.contains($0+1) ? arguments[$0+1]:nil }
        // Correction QA may save dictionary entries, so use a disposable store, never the user's.
        let checkStore=(correctionCheck ?? acousticReport).map { URL(fileURLWithPath:$0).deletingPathExtension().appendingPathExtension("store") }
        if acousticPath != nil,let checkStore {
            let isolated=LocalStore(root:checkStore)
            if var config=LocalStore().load(Configuration.self,"configuration.json") {
                // Explicit acoustic QA may select hardware without touching the
                // user's settings or relying on a disconnected saved device.
                if let index=arguments.firstIndex(of:"--acoustic-check-microphone"),arguments.indices.contains(index+1) {
                    config.microphoneUID=arguments[index+1]
                }
                try? isolated.save(config,"configuration.json")
            }
        }
        state=AppState(replayMode:replayPath != nil || deliveryCheck != nil,store:LocalStore(root:checkStore))
        buildMenus()
        window=NSWindow(contentRect:NSRect(x:0,y:0,width:1190,height:810),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
        window.title=acousticReport == nil ? "Lời":"Lời — Kiểm thử microphone"
        window.titlebarAppearsTransparent=true; window.isReleasedWhenClosed=false; window.delegate=self
        window.contentView=NSHostingView(rootView:ThemedRoot(state:state) { MainView() }); window.center()
        hud=FloatingPanel(contentRect:NSRect(x:0,y:0,width:HUDLayout.width,height:HUDLayout.baseHeight),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        hud.title="Nhập nhanh Lời"
        hud.level = .floating; hud.isOpaque=false; hud.backgroundColor = .clear; hud.hasShadow=true
        hud.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]; hud.hidesOnDeactivate=false
        let hostedHUD=NSHostingView(rootView:ThemedRoot(state:state) { HUDView(warningText:nil) })
        // The panel owns its height, including updates received while ordered out.
        hostedHUD.sizingOptions=[]
        hud.contentView=hostedHUD
        correctionPanel=FloatingPanel(contentRect:NSRect(x:0,y:0,width:344,height:166),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        correctionPanel.title="Ghi nhớ cách viết"
        correctionPanel.level = .floating; correctionPanel.isOpaque=false; correctionPanel.backgroundColor = .clear; correctionPanel.hasShadow=true
        correctionPanel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]; correctionPanel.hidesOnDeactivate=false
        correctionPanel.contentView=NSHostingView(rootView:ThemedRoot(state:state) { CorrectionSuggestionView() })
        limitPanel=FloatingPanel(contentRect:NSRect(x:0,y:0,width:424,height:206),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        limitPanel.title="Giới hạn ghi âm cuộc họp"
        limitPanel.level = .floating
        limitPanel.isOpaque=false
        limitPanel.backgroundColor = .clear
        limitPanel.hasShadow=true
        limitPanel.hidesOnDeactivate=false
        limitPanel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
        limitSubscription=state.$limitPrompt.sink { [weak self] prompt in
            guard let self else { return }
            guard let prompt else { self.limitPanel.orderOut(nil); self.limitPanel.contentView=nil; return }
            self.limitPanel.contentView=NSHostingView(rootView:ThemedRoot(state:self.state) { MeetingLimitView(prompt:prompt) })
            let screen=NSScreen.screens.first{$0.frame.contains(NSEvent.mouseLocation)} ?? NSScreen.main
            if let frame=screen?.visibleFrame {
                self.limitPanel.setFrameOrigin(NSPoint(x:frame.midX-212,y:frame.midY-103))
            }
            self.limitPanel.orderFrontRegardless()
        }
        state.showWindow={ [weak self] in self?.openWindow() }
        state.showTranslation={ [weak self] text,copied in self?.previewTranslation(text,copied:copied) }
        state.showHUD={ [weak self] in self?.dismissTranslation(); self?.openHUD() }
        state.toggleHUD={ [weak self] in self?.hudPresentation.toggle() }
        state.hideHUD={ [weak self] in self?.hudPresentation.dismiss() }
        hudPresentation.onShow={ [weak self] in self?.state.hotkeys.enableEscape(true); self?.presentHUD() }
        hudPresentation.onHide={ [weak self] in self?.hud.orderOut(nil); if let self { self.state.hotkeys.enableEscape(self.state.phase != "idle") } }
        visibilitySubscription=state.$phase.removeDuplicates()
            .sink { [weak self] phase in
                guard let self else { return }
                self.hudPresentation.update(phase:phase)
                self.state.hotkeys.enableEscape(self.hudPresentation.isVisible || phase != "idle")
            }
        correctionSubscription=state.$pendingCorrection.map { $0?.id }.removeDuplicates().sink { [weak self] id in
            DispatchQueue.main.async {
                guard let self,self.state.pendingCorrection?.id == id else { return }
                self.correctionDeadline?.cancel(); self.correctionPanel.orderOut(nil)
                guard let id,self.state.phase == "idle" else { return }
                let screen=NSScreen.screens.first{$0.frame.contains(NSEvent.mouseLocation)} ?? NSScreen.main!
                let frame=screen.visibleFrame
                self.correctionPanel.setFrameOrigin(NSPoint(x:frame.maxX-364,y:frame.minY+25))
                self.correctionPanel.orderFrontRegardless()
                self.correctionDeadline=Task { @MainActor [weak self] in
                    do { try await Task.sleep(nanoseconds:12_000_000_000); try Task.checkCancellation() } catch { return }
                    if self?.state.pendingCorrection?.id == id { self?.correctionPanel.orderOut(nil) }
                }
            }
        }
        item=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        item.button?.image=LoiBrand.menuIcon()
        let menu=NSMenu()
        let readyItem=NSMenuItem(title:state.gatewayState.title,action:nil,keyEquivalent:"")
        readyItem.isEnabled=false; menu.addItem(readyItem); menu.addItem(.separator())
        let gpuItem=NSMenuItem(title:"",action:nil,keyEquivalent:"")
        gpuItem.isEnabled=false; menu.addItem(gpuItem)
        gpuSubscription=state.$gpuStatus.removeDuplicates().sink { gpuItem.title=$0 }
        let warning=state.warningPublisher
        readinessSubscription=state.$gatewayState.removeDuplicates()
            .combineLatest(state.$activeMeetingID.removeDuplicates(),state.$meetingPaused.removeDuplicates(),warning)
            .sink { [weak self] ready,meeting,paused,issue in
                let title=issue.map { (ready == .ready ? "máy chủ" : ready.title)+" · "+$0 } ?? ready.title
                let label=title+(meeting == nil ? "":(paused ? " · Đã tạm dừng cuộc họp":" · Đang ghi cuộc họp"))
                let needsAttention=issue != nil || ready == .gpuUnavailable || ready == .modelUnavailable
                self?.item?.length = !needsAttention ? NSStatusItem.squareLength : NSStatusItem.variableLength
                self?.item?.button?.imagePosition = !needsAttention ? .imageOnly : .imageLeading
                self?.item?.button?.title = !needsAttention ? "" : " ⚠️"
                readyItem.title=label
                self?.item?.button?.toolTip="Lời · \(label)"
                self?.item?.button?.setAccessibilityLabel("Lời · \(label)")
            }
        for (title,selector,key) in [("Mở Lời",#selector(openWindow),""),("Bắt đầu / dừng nói",#selector(dictate),""),("Thanh nhập nhanh",#selector(openHUD),""),("Bắt đầu / kết thúc cuộc họp",#selector(meeting),""),("Cài đặt",#selector(settings),","),("Thoát Lời",#selector(quit),"q")] {
            let entry=NSMenuItem(title:title,action:selector,keyEquivalent:key); entry.target=self; menu.addItem(entry)
        }
        item.menu=menu
        subscription=state.$liveText.map(\.isEmpty).removeDuplicates()
            .combineLatest(state.$micExcluded.removeDuplicates(),warning)
            .sink { [weak self] empty,excluded,warn in
                guard let self else { return }
                hostedHUD.rootView=ThemedRoot(state:self.state) { HUDView(warningText:warn) }
                self.resizeHUD(empty:empty,excluded:excluded,warn:warn != nil)
            }
        dockSubscription=state.$config.map(\.menuBarOnly).removeDuplicates()
            .combineLatest(state.$activeMeetingID.removeDuplicates())
            .sink { [weak self] hidden,meeting in
                guard let self else { return }
                NSApp.setActivationPolicy(!hidden || meeting != nil || self.window.isVisible ? .regular : .accessory)
            }
        if !state.config.menuBarOnly { openWindow() }
        if let deliveryCheck {
            DeliveryCheck.configure(state:state,reportPath:deliveryCheck,correction:correctionCheck != nil)
        } else if let replayPath {
            Task { await runReplay(path:replayPath,arguments:arguments) }
        } else { state.launch() }
        if let index=arguments.firstIndex(of:"--selection-translation-check-report"),arguments.indices.contains(index+1) {
            SelectedTranslationCheck.configure(state,report:URL(fileURLWithPath:arguments[index+1]))
        }
        if let acousticPath,let acousticReport {
            do { try AcousticCheck.configure(state:state,input:URL(fileURLWithPath:acousticPath),report:URL(fileURLWithPath:acousticReport)) }
            catch { state.error=error.localizedDescription }
        }
        if let index=arguments.firstIndex(of:"--readiness-check-report"),arguments.indices.contains(index+1) {
            Task { @MainActor in
                let began=ProcessInfo.processInfo.systemUptime,historyCount=state.history.count
                while state.gatewayState != .ready,ProcessInfo.processInfo.systemUptime-began<90 {
                    try? await Task.sleep(nanoseconds:200_000_000)
                }
                let initialReady=state.gatewayState == .ready
                let initialMS=(ProcessInfo.processInfo.systemUptime-began)*1000
                if initialReady { try? await Task.sleep(nanoseconds:17_000_000_000) }
                let report:[String:Any]=["initialReady":initialReady,"initialReadyMS":initialMS,
                    "finalState":state.gatewayState.rawValue,"completedChecks":state.readiness.completedChecks,
                    "microphoneUID":state.capture.activeMicUID,"historyUnchanged":state.history.count == historyCount,
                    "asrModel":state.config.asrModel,"textModel":state.config.textModel]
                try? JSONSerialization.data(withJSONObject:report,options:.sortedKeys).write(to:URL(fileURLWithPath:arguments[index+1]),options:.atomic)
                if arguments.contains("--quit-after-readiness-check") { NSApp.terminate(nil) }
            }
        }
        if let index=arguments.firstIndex(of:"--shortcut-status-report"),arguments.indices.contains(index+1) {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds:1_000_000_000)
                state.refreshCommandShortcut()
                let report:[String:Any]=["accessibilityGranted":InsertionService.trusted,"monitorPermission":state.commandTap.hasAccessibilityPermission,"globalMonitorReady":state.commandTap.isGloballyReady,"trigger":state.config.effectiveDictationTrigger.rawValue,"bundlePath":Bundle.main.bundleURL.path,"toggleRegistered":state.hotkeys.toggleRegistered,"translationRegistered":state.hotkeys.translationRegistered,"translationShortcut":state.config.effectiveTranslationShortcut.label]
                try? JSONSerialization.data(withJSONObject:report,options:.sortedKeys).write(to:URL(fileURLWithPath:arguments[index+1]),options:.atomic)
            }
        }
    }
    func runReplay(path:String,arguments:[String]) async {
        var phases:[String]=[],listeningVisible=false
        var timings:[String:Double]=[:],previousPhase="",phaseStarted=ProcessInfo.processInfo.systemUptime
        let initialHistory=state.history.count
        let observation=state.$phase.sink { [weak self] phase in
            let now=ProcessInfo.processInfo.systemUptime
            if !previousPhase.isEmpty { timings[previousPhase,default:0] += (now-phaseStarted)*1000 }
            previousPhase=phase; phaseStarted=now
            phases.append(phase)
            if phase == "listening" { listeningVisible=self?.hud.isVisible ?? false }
        }
        let delayIndex=arguments.firstIndex(of:"--startup-delay-ms")
        let delay=delayIndex.flatMap { arguments.indices.contains($0+1) ? Int(arguments[$0+1]):nil } ?? 0
        await state.replayAudio(URL(fileURLWithPath:path),copyResult:arguments.contains("--check-clipboard-fallback"),startupDelayMilliseconds:max(0,delay))
        let visibleAtCompletion=hud.isVisible,retained=state.result
        try? await Task.sleep(nanoseconds:1_800_000_000)
        let report=AudioReplayReport(inputFile:URL(fileURLWithPath:path).lastPathComponent,original:state.raw,edited:state.result,delivery:state.delivery,error:state.error,phases:phases,
            hudVisibleWhileListening:listeningVisible,hudVisibleAtCompletion:visibleAtCompletion,hudVisibleAfterDeadline:hud.isVisible,
            resultRetainedAfterHide:!retained.isEmpty && state.result == retained,historyUnchanged:state.history.count == initialHistory,captureMicrophoneUID:state.capture.activeMicUID,
            clipboardMatchesResult:arguments.contains("--check-clipboard-fallback") ? NSPasteboard.general.string(forType:.string) == state.result:nil,
            phaseMilliseconds:timings,audioStartup:state.startupMetrics)
        observation.cancel()
        if let index=arguments.firstIndex(of:"--replay-report"),arguments.indices.contains(index+1) {
            let url=URL(fileURLWithPath:arguments[index+1])
            do { try JSONEncoder().encode(report).write(to:url,options:.atomic); try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path) }
            catch { state.error="Không lưu được báo cáo replay." }
        }
        if arguments.contains("--quit-after-replay") { NSApp.terminate(nil) }
    }
    func buildMenus() {
        let main=NSMenu()
        let appItem=NSMenuItem(); let appMenu=NSMenu(title:"Lời")
        appMenu.addItem(withTitle:"Cài đặt…",action:#selector(settings),keyEquivalent:",").target=self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:"Ẩn Lời",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        appMenu.addItem(withTitle:"Thoát Lời",action:#selector(quit),keyEquivalent:"q").target=self
        appItem.submenu=appMenu; main.addItem(appItem)
        let editItem=NSMenuItem(); let edit=NSMenu(title:"Sửa")
        for (title,action,key) in [("Hoàn tác",Selector(("undo:")),"z"),("Làm lại",Selector(("redo:")),"Z"),("Cắt",#selector(NSText.cut(_:)),"x"),("Sao chép",#selector(NSText.copy(_:)),"c"),("Dán",#selector(NSText.paste(_:)),"v"),("Chọn tất cả",#selector(NSText.selectAll(_:)),"a")] { edit.addItem(withTitle:title,action:action,keyEquivalent:key) }
        editItem.submenu=edit; main.addItem(editItem); NSApp.mainMenu=main
    }
    @objc func openWindow() { NSApp.setActivationPolicy(.regular); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true) }
    private func dismissTranslation() {
        translationTimeout?.cancel()
        translationTimeout=nil
        translationPanel?.orderOut(nil)
        translationPanel=nil
    }
    private func previewTranslation(_ text:String,copied:Bool) {
        dismissTranslation()
        guard let frame=(NSScreen.screens.first{$0.frame.contains(NSEvent.mouseLocation)} ?? NSScreen.main)?.visibleFrame else { return }
        let width=min(440,frame.width-40)
        let measured=(text as NSString).boundingRect(with:NSSize(width:width-56,height:1000),options:[.usesLineFragmentOrigin,.usesFontLeading],attributes:[.font:NSFont.systemFont(ofSize:15)])
        let height=min(340,max(108,84+ceil(measured.height*1.3)))
        let rect=NSRect(x:frame.midX-width/2,y:frame.minY+60,width:width,height:height)
        let panel=FloatingPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.title="Bản dịch"
        panel.level = .floating
        panel.isOpaque=false
        panel.backgroundColor = .clear
        panel.hasShadow=true
        panel.hidesOnDeactivate=false
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
        panel.contentView=NSHostingView(rootView:ThemedRoot(state:state) { [weak self] in
            TranslationPreview(text:text,copied:copied) { self?.dismissTranslation() }
        })
        translationPanel=panel
        panel.orderFrontRegardless()
        translationTimeout=Task { [weak self] in
            do { try await Task.sleep(for:.seconds(60)) } catch { return }
            self?.dismissTranslation()
        }
    }
    @objc func openHUD() { hudPresentation.show() }
    func presentHUD() {
        refreshHUD()
        let screen=NSScreen.screens.first{$0.frame.contains(NSEvent.mouseLocation)} ?? NSScreen.main!
        let frame=screen.visibleFrame
        hud.setFrameOrigin(NSPoint(x:frame.midX-hud.frame.width/2,y:frame.minY+25)); hud.orderFrontRegardless()
    }
    func refreshHUD() {
        guard state != nil,hud != nil else { return }
        resizeHUD(empty:state.liveText.isEmpty,excluded:state.micExcluded,warn:state.loadWarning != nil)
    }
    private func resizeHUD(empty:Bool,excluded:Bool,warn:Bool) {
        let height:CGFloat=HUDLayout.baseHeight+(empty ? 0:HUDLayout.transcriptHeight)+(excluded ? 20:0)+(warn ? 24:0)
        let size=NSSize(width:HUDLayout.width,height:height)
        if hud.frame.size != size { hud.setContentSize(size) }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool { openWindow(); return true }
    @objc func dictate() { state.toggleDictation() }
    @objc func meeting() { Task { if state.activeMeetingID == nil { await state.startMeeting() } else { await state.stopMeeting() } }; state.section="meetings"; openWindow() }
    @objc func settings() { state.section="settings"; openWindow() }
    @objc func quit() { NSApp.terminate(nil) }
    func windowShouldClose(_ sender:NSWindow)->Bool { sender.orderOut(nil); if state.config.menuBarOnly && state.activeMeetingID == nil { NSApp.setActivationPolicy(.accessory) }; return false }
    func applicationShouldTerminate(_ sender:NSApplication)->NSApplication.TerminateReply {
        guard state.activeMeetingID != nil else { state.tunnel.stop(); return .terminateNow }
        let alert=NSAlert(); alert.messageText="Kết thúc cuộc họp và thoát Lời?"; alert.informativeText="Lời sẽ hoàn thiện các file audio trước khi thoát."; alert.addButton(withTitle:"Kết thúc và thoát"); alert.addButton(withTitle:"Tiếp tục cuộc họp")
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        Task { await state.stopMeeting(); state.tunnel.stop(); sender.reply(toApplicationShouldTerminate:true) }
        return .terminateLater
    }
}
@main struct LoiMain {
    @MainActor static func main() {
        let app=NSApplication.shared
        let arguments=ProcessInfo.processInfo.arguments
        if let index=arguments.firstIndex(of:"--render-meeting-preview"),arguments.indices.contains(index+1) {
            app.setActivationPolicy(.prohibited)
            do { try MeetingDesignPreview.render(to:URL(fileURLWithPath:arguments[index+1])) }
            catch { fputs("Meeting preview failed.\n",stderr) }
            return
        }
        let delegate=AppDelegate(); app.delegate=delegate; app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }
}
