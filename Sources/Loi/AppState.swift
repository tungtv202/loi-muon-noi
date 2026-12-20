import AppKit
import Combine
import SwiftUI
import AVFoundation
import Carbon

@MainActor final class AppState:ObservableObject {
    @Published var config:Configuration
    @Published var key=""
    @Published var status="Chưa kết nối máy chủ"
    @Published var error=""
    @Published var phase="idle" {
        didSet {
            guard ServerPressure.processing(oldValue) != ServerPressure.processing(phase) else { return }
            latencyTask?.cancel()
            slowResponse=false
            if ServerPressure.processing(phase) {
                latencyTask=Task { [weak self] in
                    do { try await Task.sleep(for:.seconds(3)) } catch { return }
                    self?.slowResponse=true
                }
            }
        }
    }
    private var latencyTask:Task<Void,Never>?
    private var pressureTask:Task<Void,Never>?
    @Published private(set) var gpuStatus=""
    @Published private(set) var pressureWarning:String?
    @Published private(set) var slowResponse=false
    var warningPublisher:some Publisher<String?,Never> {
        $pressureWarning.combineLatest($slowResponse)
            .map { pressure,slow in pressure ?? (slow ? "Phản hồi chậm" : nil) }.removeDuplicates()
    }
    var loadWarning:String? { pressureWarning ?? (slowResponse ? "Phản hồi chậm" : nil) }
    @Published var liveText=""
    @Published var result=""
    @Published var raw=""
    @Published var delivery=""
    @Published var devices:[AudioDevice]=[]
    @Published var applications:[AudioDevice]=[]
    @Published var asrModels=["turbo","large-v3"]
    @Published var textModels=["qwen3.5:9b"]
    @Published var dictionary:[DictionaryEntry]
    @Published var history:[DictationRecord]
    @Published var meetings:[MeetingRecord]=[]
    @Published var loadingMeetings=false
    @Published var selectedMeetingID:String?
    @Published var activeMeetingID:String?
    @Published var meetingPaused=false
    @Published private(set) var limitPrompt:MeetingLimitPrompt?
    private var limitTask:Task<Void,Never>?
    private var limitDeadline:ContinuousClock.Instant?
    private var remainingRecording:Duration = .zero
    private var pauseTask:Task<Void,Never>?
    private var stopTask:Task<Void,Never>?
    @Published var micUnavailable=false
    @Published var meetingStarting=false
    @Published var micExcluded=false
    @Published var meetingLive:[String:String]=[:]
    @Published var pendingCorrection:Correction?
    @Published var isConnecting=false
    @Published var gatewayState:GatewayReadyState = .preparing
    let readiness=GatewayReadiness()
    private var readinessTask:Task<Void,Never>?
    private var readinessEnabled=false
    private var lastSavedKey=""
    private var readinessError:String?
    @Published var summaryBusy=false
    @Published var translationBusy=false
    @Published var translationNotice=""
    @Published private(set) var translatingSegmentIDs=Set<String>()
    @Published private(set) var summaryRunID:String?
    private var translationTask:Task<Void,Never>?
    private var nextTranslationRetry=Date.distantPast
    private var translationFailures=0
    @Published var section="dictation"
    let audioMeter=AudioMeter()
    let meetingAudioActivity=MeetingAudioActivity()
    @Published var replaying=false
    @Published var commandShortcutReady=false
    let store:LocalStore
    let capture=AudioCapture()
    let diagnostics=DiagnosticRunner()
    let router=AudioRouter()
    let hotkeys=HotkeyManager()
    let commandTap=CommandTapMonitor()
    let insertion=InsertionService()
    let translationInsertion=InsertionService()
    private var selectionTranslationTask:Task<Void,Never>?
    var onSelectionTranslationCompleted:((String,Bool,Bool)->Void)?
    let tunnel=TunnelManager()
    var showHUD:(()->Void)?
    var hideHUD:(()->Void)?
    var toggleHUD:(()->Void)?
    var showWindow:(()->Void)?
    // Explicit acoustic QA uses an isolated store and never inserts or copies into other apps.
    var acousticCheck=false
    var onAcousticCheckBegin:(()->Void)?
    var onAcousticCheckPCM:((Data)->Void)?
    private var archive:AudioArchive?
    private var dictConnection:StreamingConnection?
    private var meetingChunkQueuedAt:[String:Double]=[:]
    private var meetingStreamChunks=Set<String>()
    private var meetingStreamGeneration=UUID()
    private var meetingConnection:StreamingConnection?
    private var pending:Task<Void,Never>?
    private var startupTask:Task<Void,Never>?
    private var micStartTask:Task<Void,Error>?
    private var firstAudioTask:Task<Void,Never>?
    private var microphoneReadiness=MicrophoneReadiness()
    private var micRequest:MicStartRequest?
    private var startupAudio=StartupAudioBuffer()
    private var streamReady=false
    private var dictEnded:Double?
    private(set) var startupMetrics=AudioStartupMetrics()
    private var retryTask:Task<Void,Never>?
    private var summaryTask:Task<Void,Never>?
    private var busyChunks=Set<String>()
    private var instance=""
    private let catalogCache=PreparationCache<GatewayIdentity,[(String,String)]>()
    private let warmCache=PreparationCache<WarmIdentity,Bool>()
    private var gatewayIdentity:GatewayIdentity?
    private var generation=UUID()
    private var holding=false
    private var releaseExpected=false
    private var nextRetry=Date.distantPast
    private var retryFailures=0
    private var qualityTask:Task<Void,Never>?
    private var nextQualityCheck=Date.distantPast
    private var dictFrames=0
    private var dictStarted=0.0
    private var meetingOrigin=0.0
    private var timer:Timer?
    private var lastSummary=Date.distantPast
    private var observers:[NSObjectProtocol]=[]
    private var lastConfig:Configuration
    var isDictating:Bool { phase == "listening" || phase == "preparing" }
    var meeting:MeetingRecord? { meetings.first { $0.id == activeMeetingID } }
    var dictationShortcutLabel:String { config.effectiveDictationTrigger == .customShortcut ? config.shortcuts[2].label:config.effectiveDictationTrigger.title }
    var hudShortcutHint:String { isDictating ? "Bấm \(dictationShortcutLabel) lần nữa để chèn":"Bấm \(dictationShortcutLabel) để nói" }
    var compactHUDShortcutHint:String {
        let key=config.effectiveDictationTrigger == .rightCommandAndMenu ? "⌘ phải hoặc Menu" : config.effectiveDictationTrigger == .rightCommand ? "⌘ phải":(config.effectiveDictationTrigger == .leftCommand ? "⌘ trái":dictationShortcutLabel)
        return "\(key) · \(isDictating ? "Bấm để chốt":"Bấm để nói")"
    }
    var dictationShortcutHint:String { "Bấm \(dictationShortcutLabel) để nói · Bấm lần nữa để chèn · Esc hủy" }
    var phaseTitle:String { ["idle":"Sẵn sàng lắng nghe","preparing":"Đang mở microphone…","listening":"Đang nghe…","finalizing":"Đang chốt lời nói…","editing":"Đang sửa diễn đạt…","translating":"Đang dịch vùng chọn…"][phase] ?? phase }
    var api:ModelAPI { ModelAPI(config:config,key:key) }
    var vocabulary:String { dictionary.filter(\.enabled).map(\.canonical).joined(separator:", ").prefix(1800).description }
    init(replayMode:Bool = false,store:LocalStore = LocalStore()) {
        self.store=store
        let cfg=store.load(Configuration.self,"configuration.json") ?? Configuration()
        config=cfg; lastConfig=cfg; key=""
        dictionary=store.load([DictionaryEntry].self,"dictionary.json") ?? []
        history=store.load([DictationRecord].self,"dictations.json") ?? []
        readiness.onChange={ [weak self] value in self?.gatewayState=value }
        if !replayMode { loadMeetings() }
        devices=AudioCapture.devices()
        capture.onPacket = { [weak self] packet in self?.router.receive(packet) }
        capture.onError = { [weak self] message in Task { @MainActor in self?.error=message } }
        router.onDictation = { [weak self] time,pcm in Task { @MainActor in self?.receiveDictation(pcm,hostTime:time) } }
        router.onLevel = { [weak self] level in Task { @MainActor in
            guard let self,self.phase == "listening" else { return }
            self.audioMeter.update(level)
        } }
        router.onSourceLevel = { [weak self] source,level in Task { @MainActor in
            guard let self,self.activeMeetingID != nil,!self.meetingPaused else { return }
            self.meetingAudioActivity.receive(source:source,level:source == "mic" && self.micExcluded ? 0:level)
        } }
        hotkeys.onAction = { [weak self] index,pressed,time in
            guard let self else { return }
            if index == 0,pressed { self.toggleHUD?(); Task { await self.connect(warmText:false) } }
            if index == 1 { if pressed { self.beginDictation(time:time,requiresRelease:true) } else { self.endDictation(time:time) } }
            if (index == 2 || index == 5), self.config.effectiveDictationTrigger == .rightCommandAndMenu {
                self.commandTap.menu(pressed:pressed,shifted:index == 5,time:time)
                return
            }
            if index == 2,pressed,!IsSecureEventInputEnabled(),(NSApp.keyWindow?.firstResponder as? RecorderButton)?.recording != true { self.toggleDictation(time:time) }
            if index == 3,pressed { self.cancelDictation() }
            if index == 4,pressed { self.translateSelectedText() }
        }
        insertion.onCorrection = { [weak self] correction in
            guard let self,self.phase == "idle" else { return }
            if self.pendingCorrection != correction { self.pendingCorrection=correction }
        }
        commandTap.onTranslate={ [weak self] in self?.translateSelectedText() }
        commandTap.onTap={ [weak self] time in self?.toggleDictation(time:time) }
        if !replayMode {
            do { try hotkeys.register(config.registeredShortcuts,customToggle:config.toggleBinding != nil,translation:config.effectiveTranslationShortcut,dual:config.effectiveDictationTrigger == .rightCommandAndMenu) } catch { self.error=error.localizedDescription }
            refreshCommandShortcut()
        }
        for name in [AVCaptureDevice.wasConnectedNotification,AVCaptureDevice.wasDisconnectedNotification] {
            observers.append(NotificationCenter.default.addObserver(forName:name,object:nil,queue:.main) { [weak self] notification in
                Task { @MainActor in
                    guard let self else { return }; self.devices=AudioCapture.devices()
                    if notification.name == AVCaptureDevice.wasDisconnectedNotification,
                       let device=notification.object as? AVCaptureDevice,
                       device.uniqueID == self.capture.activeMicUID {
                        self.error="Microphone vừa mất kết nối. Chọn lại nguồn để tiếp tục."
                        if self.isDictating { self.cancelDictation() }
                        self.micUnavailable=true
                        await self.capture.stopMic()
                        if self.config.microphoneFallback { self.config.microphoneUID=""; self.saveConfiguration(); await self.recoverMicrophone() }
                    }
                }
            })
        }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.willSleepNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in guard let self else { return }; self.readinessTask?.cancel(); self.readinessTask=nil; self.pressureTask?.cancel(); self.pressureWarning=nil; self.readiness.invalidate(sleeping:true); self.catalogCache.invalidate(); self.warmCache.invalidate(); self.cancelDictation(keepGate:true); await self.pauseMeeting(); self.error="Đã tạm dừng trước khi sleep. Bấm tiếp tục khi sẵn sàng." }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main) { [weak self] _ in
            Task { @MainActor in guard let self,self.readinessEnabled else { return }; self.startReadinessMaintenance() }
        })
        if !replayMode { timer=Timer.scheduledTimer(withTimeInterval:2,repeats:true) { [weak self] _ in Task { @MainActor in self?.tick() } } }
    }
    func launch() {
        readinessEnabled=true
        Task {
            let stored=await Task.detached { Secrets.read() }.value
            if key.isEmpty { key=stored }
            startReadinessMaintenance()
        }
    }
    private func startReadinessMaintenance() {
        pressureTask?.cancel()
        pressureWarning=nil
        pressureTask=Task { [weak self] in
            var pressure=ServerPressure()
            while !Task.isCancelled {
                guard let config=self?.lastConfig,let key=self?.key else { return }
                var sample:[String:Any]?
                if !key.isEmpty {
                    sample=try? await ModelAPI(config:config,key:key).request("load",timeout:2)
                }
                guard !Task.isCancelled else { return }
                guard !Task.isCancelled else { return }
                if let gpu=sample?["gpu"] as? [String:Any],let used=gpu["utilization"] as? Int,let free=gpu["freeMiB"] as? Int {
                    self?.gpuStatus=String(format:"GPU %d%% · VRAM trống %.1f GiB",used,Double(free)/1024)
                } else { self?.gpuStatus="Chưa có số liệu GPU" }
                var warning=pressure.observe(sample)
                if let self,let record=self.meeting,let run=record.activeRun {
                    let pending=record.chunks.filter { !run.completedChunks.contains($0.id) }
                    let now=ProcessInfo.processInfo.systemUptime
                    for chunk in pending where self.meetingChunkQueuedAt[record.id+chunk.id] == nil { self.meetingChunkQueuedAt[record.id+chunk.id]=now }
                    let age=pending.compactMap { self.meetingChunkQueuedAt[record.id+$0.id] }.map { now-$0 }.max() ?? 0
                    if age>10 { warning="Đang chờ nhận dạng · \(Int(age)) giây" }
                }
                if self?.pressureWarning != warning { self?.pressureWarning=warning }
                // Shorten the idle interval as soon as a shortcut or meeting starts.
                for _ in 0..<4 {
                    do { try await Task.sleep(for:.seconds(2)) } catch { return }
                    if warning != nil || key.isEmpty || self?.phase != "idle" || self?.activeMeetingID != nil { break }
                }
            }
        }
        readinessTask?.cancel()
        readinessTask=Task { [weak self] in
            while !Task.isCancelled {
                guard self?.readinessEnabled == true else { return }
                await self?.connect(warmText:false)
                do { try await Task.sleep(nanoseconds:15_000_000_000) } catch { return }
            }
        }
    }
    func saveConfiguration() {
        do {
            if config.shortcuts != lastConfig.shortcuts || config.effectiveDictationTrigger != lastConfig.effectiveDictationTrigger || config.effectiveTranslationShortcut != lastConfig.effectiveTranslationShortcut {
                try hotkeys.register(config.registeredShortcuts,customToggle:config.toggleBinding != nil,translation:config.effectiveTranslationShortcut,dual:config.effectiveDictationTrigger == .rightCommandAndMenu)
            }
            refreshCommandShortcut()
            try store.save(config,"configuration.json")
            let secret=key
            if !secret.isEmpty { Task.detached { try? Secrets.save(secret) } }
            let preparationChanged=PreparationIdentity(config) != PreparationIdentity(lastConfig) || secret != lastSavedKey
            lastSavedKey=secret
            lastConfig=config
            if preparationChanged {
                readiness.invalidate(); catalogCache.invalidate(); warmCache.invalidate()
                if readinessEnabled { startReadinessMaintenance() }
            }
        } catch { config.shortcuts=lastConfig.shortcuts; config.dictationTrigger=lastConfig.dictationTrigger; config.translationShortcut=lastConfig.translationShortcut; self.error=error.localizedDescription }
    }
    func authorizeKeychain() {
        guard !key.isEmpty else { error="Kết nối máy chủ hoặc nhập khóa trước khi lưu Keychain."; return }
        let secret=key
        Task {
            do { try await Task.detached { try Secrets.save(secret,interactive:true) }.value; error="" }
            catch { self.error=error.localizedDescription }
        }
    }
    func connect(warmText:Bool) async {
        guard !isConnecting else { return }
        isConnecting=true; defer { isConnecting=false }
        do {
            try await prepare(warmText:warmText)
            if error == readinessError { error="" }
            readinessError=nil
        }
        catch is CancellationError {}
        catch { status=readiness.state.title; readinessError=error.localizedDescription; self.error=error.localizedDescription }
    }
    private func prepare(warmText:Bool) async throws {
        let snapshot=config
        try await readiness.ensure(PreparationIdentity(snapshot)) { [self] in
            try await performPreparation(snapshot)
        }
    }
    private func gatewayKey(config:Configuration) async throws -> String {
        if !key.isEmpty { return key }
        let stored=await Task.detached { Secrets.read() }.value
        if !stored.isEmpty { return stored }
        guard config.manageTunnel else { throw APIError.message("Nhập khóa gateway trong Cài đặt rồi lưu kết nối.") }
        return try await tunnel.provisionKey(config:config)
    }
    private func performPreparation(_ snapshot:Configuration) async throws {
        let foregroundStatus=readiness.state != .ready
        if foregroundStatus { status="Đang kết nối máy chủ…" }
        try await tunnel.connect(config:snapshot)
        try Task.checkCancellation()
        if key.isEmpty {
            // SSH bootstrap is authorized and never waits on a hidden Keychain prompt.
            key=try await gatewayKey(config:snapshot)
            try Task.checkCancellation()
        }
        let client=ModelAPI(config:snapshot,key:key),actual=try await client.health()
        try Task.checkCancellation()
        let identity=GatewayIdentity(endpoint:client.config.gatewayURL,instance:actual,key:client.key)
        if gatewayIdentity != identity { catalogCache.invalidate(); warmCache.invalidate(); gatewayIdentity=identity }
        instance=actual
        do {
            // Catalog is independent of CUDA readiness; share launch/shortcut requests.
            async let catalog=catalogCache.value(for:identity,ttl:60) { try await client.catalog() }
            if foregroundStatus { status="Đang chuẩn bị \(client.config.asrModel)…" }
            // The gateway returns the resident ASR job immediately; recheck after every heartbeat
            // so a gateway restart is detected even though its machine identity is unchanged.
            _ = try await warmCache.value(for:WarmIdentity(gateway:identity,role:"asr",model:client.config.asrModel),ttl:0) {
                try await client.warm(role:"asr",model:client.config.asrModel); return true
            }
            let names=try await catalog
            let asr=names.filter { $0.1 == "asr" }.map(\.0),text=names.filter { $0.1 == "text" }.map(\.0)
            if asrModels != asr { asrModels=asr }; if textModels != text { textModels=text }
            if snapshot.polish {
                if foregroundStatus { status="Đang chuẩn bị model biên tập…" }
                _ = try await warmCache.value(for:WarmIdentity(gateway:identity,role:"text",model:client.config.textModel),ttl:240) {
                    try await client.warm(role:"text",model:client.config.textModel); return true
                }
            }
        } catch is CancellationError { throw CancellationError() }
        catch let failure as GatewayPreparationFailure { throw failure }
        catch {
            // Recheck reachability before labelling a model failure as a lost connection.
            _ = try await client.health()
            if let load=try? await client.request("load",timeout:2), load["gpu"] is NSNull {
                throw GatewayPreparationFailure(state:.gpuUnavailable,
                    message:"Đã kết nối máy chủ nhưng GPU chưa sẵn sàng. Kiểm tra driver NVIDIA hoặc việc gán GPU cho máy ảo trên server.")
            }
            throw GatewayPreparationFailure(state:.modelUnavailable,
                message:"Đã kết nối máy chủ nhưng chưa chuẩn bị được model. "+error.localizedDescription)
        }
        try Task.checkCancellation()
        status="máy chủ · Sẵn sàng"
    }
    func refreshCommandShortcut() {
        commandTap.configure(config.effectiveDictationTrigger)
        let ready=commandTap.isGloballyReady
        if commandShortcutReady != ready { commandShortcutReady=ready }
    }
    func toggleDictation(time:Double = ProcessInfo.processInfo.systemUptime) {
        if isDictating { endDictation(time:time) }
        else if phase == "idle" { beginDictation(time:time) }
    }
    var showTranslation:((String,Bool)->Void)?
    func translateSelectedText() {
        guard phase == "idle",!meetingStarting else { error="Chờ lượt hiện tại kết thúc rồi dịch vùng chọn."; return }
        guard !IsSecureEventInputEnabled() else { error="Không đọc văn bản khi đang nhập nội dung bảo mật."; return }
        translationInsertion.capture(allowing:config.effectiveTranslationShortcut,selectedTextOnly:true)
        guard let source=translationInsertion.selectedSource else { error=translationInsertion.failureMessage; translationInsertion.discardSelection(); return }
        insertion.stopObservingCorrection(); pendingCorrection=nil
        generation=UUID(); let current=generation
        phase="translating"; liveText=""; error=""; delivery=""; showHUD?(); hotkeys.enableEscape(true)
        let snapshot=config
        selectionTranslationTask=Task {
            defer { if generation == current { translationInsertion.discardSelection() } }
            do {
                try await tunnel.connect(config:snapshot)
                if key.isEmpty { key=try await gatewayKey(config:snapshot) }
                try Task.checkCancellation()
                let client=ModelAPI(config:snapshot,key:key)
                let output=try await SelectedTranslationFlow.run(source:source,
                    translate:{try await client.translateSelection($0)},verify:{try await client.verifySelectionTranslation(original:$0,translated:$1)},
                    replace:{ [weak self] text in
                        guard let self,self.generation == current,!Task.isCancelled else { return false }
                        return await self.translationInsertion.insert(text)
                    },copy:{ [weak self] text in
                        guard let self,self.generation == current,!Task.isCancelled else { return false }
                        return self.translationInsertion.copyFallback(text)
                    })
                guard generation == current else { return }
                result=output.text; raw=source
                delivery=output.inserted ? "Đã thay vùng chọn bằng bản dịch":(output.copied ? "Bản dịch đã sao chép — Dán để dùng":"Chưa chèn được bản dịch; kết quả ở Nhập giọng nói.")
                if !output.inserted { showTranslation?(output.text,output.copied) }
                phase="idle"; hideHUD?()
                onSelectionTranslationCompleted?(output.text,output.inserted,output.copied)
            } catch {
                guard generation == current else { return }
                phase="idle"; hideHUD?()
                if !(error is CancellationError) { self.error=error.localizedDescription }
            }
        }
    }
    func beginDictation(time:Double = ProcessInfo.processInfo.systemUptime,requiresRelease:Bool = false) {
        guard !holding else { return }
        guard !meetingStarting else { error="Chờ cuộc họp chuẩn bị xong rồi bắt đầu nói."; return }
        error=""
        holding=true; releaseExpected=requiresRelease
        let safe=router.gate.begin(time)
        markExclusion(begin:true,time:time)
        if !safe { error="Event phím đến muộn hơn audio đã lưu; mic họp đang bị chặn an toàn. Dừng/tiếp tục cuộc họp để phục hồi." }
        guard phase == "idle" else { error="Lượt trước đang xử lý; chờ tín hiệu sẵn sàng rồi nói."; return }
        if acousticCheck { onAcousticCheckBegin?() }
        generation=UUID(); let current=generation
        pendingCorrection=nil; replaying=false
        dictStarted=time; dictEnded=nil; startupMetrics=AudioStartupMetrics(); router.gate.listen(time)
        microphoneReadiness.begin(current,at:time)
        startupAudio=StartupAudioBuffer(); streamReady=false
        phase="preparing"; liveText=""; delivery=""; dictFrames=0; audioMeter.update(0)
        diagnostics.start()
        let request=MicStartRequest(),microphone=config.microphoneUID,capture=self.capture
        micRequest=request
        // Start hardware independently of AX target lookup and all network/model preparation.
        let microphoneTask=Task.detached(priority:.userInitiated) { try await capture.startMic(uid:microphone,request:request) }
        micStartTask=microphoneTask
        firstAudioTask=Task { [weak self] in
            do { try await Task.sleep(nanoseconds:8_000_000_000) } catch { return }
            guard let self,self.generation == current,self.holding,
                  self.microphoneReadiness.timedOut(current,at:ProcessInfo.processInfo.systemUptime) else { return }
            self.cancelDictation()
            self.error="Microphone chưa cấp âm thanh sau 8 giây. Kiểm tra thiết bị và quyền microphone rồi thử lại."
        }
        insertion.capture(allowing:config.toggleBinding)
        showHUD?(); hotkeys.enableEscape(true)
        startupTask=Task {
            do {
                async let remote:Void=prepare(warmText:false)
                try await microphoneTask.value
                try Task.checkCancellation()
                guard generation == current else { return }
                micUnavailable=false
                startupMetrics.microphoneReadyMilliseconds=max(0,ProcessInfo.processInfo.systemUptime-dictStarted)*1000
                await insertion.retryCaptureIfNeeded()
                if config.insertAutomatically,!insertion.hasCapturedTarget { delivery=insertion.failureMessage }
                try await remote
                try Task.checkCancellation()
                guard generation == current else { return }
                let connection=StreamingConnection()
                connection.onSegment = { [weak self] segment in
                    guard let self,self.generation == current else { return }
                    self.liveText=segment.text
                }
                connection.onError = { [weak self] message in guard let self,self.generation == current else { return }; self.error=message }
                do {
                    try await connection.open(api:api,purpose:"dictation",run:current.uuidString,sources:["dictation"],vocabulary:vocabulary)
                    try Task.checkCancellation()
                    guard generation == current else { connection.close(); return }
                    dictConnection=connection
                    try await flushStartupAudio(connection,current:current)
                } catch { connection.close(); throw error }
            } catch {
                guard generation == current else { return }
                cancelDictation()
                status="Chưa sẵn sàng"
                if !(error is CancellationError) { self.error=error.localizedDescription }
            }
        }
    }
    func endDictation(time:Double = ProcessInfo.processInfo.systemUptime,replay:Bool = false,copyReplayResult:Bool = false) {
        guard holding else { return }
        holding=false; router.gate.end(time); markExclusion(begin:false,time:time)
        firstAudioTask?.cancel(); firstAudioTask=nil
        microphoneReadiness.stop()
        guard phase == "preparing" || phase == "listening" else { return }
        dictEnded=time
        let current=generation,finished=Date(),seconds=max(0,time-dictStarted),snapshot=config
        let startup=startupTask,microphoneTask=micStartTask,request=micRequest
        phase="finalizing"
        pending=Task {
            defer { if generation == current { try? store.save(startupMetrics,"diagnostics/last-startup.json") } }
            _ = try? await microphoneTask?.value
            guard generation == current,!Task.isCancelled else { return }
            if activeMeetingID == nil || meetingPaused || !config.meetingMicrophone { await capture.stopMic(owner:request?.id) }
            await router.drain()
            await Task.yield()
            await startup?.value
            guard generation == current,!Task.isCancelled,let connection=dictConnection else { return }
            defer { diagnostics.finish(api:ModelAPI(config:snapshot,key:key)) }
            do {
                let segments=try await connection.finish()
                guard generation == current else { return }
                if segments.contains(where:{$0.isUncertain}) { throw APIError.message("Có đoạn nhận dạng chưa chắc đúng. Chưa tự chèn để tránh đưa lời đoán vào ô nhập.") }
                let original=segments.map(\.text).filter{!$0.isEmpty}.joined(separator:" ")
                raw=original
                guard !original.isEmpty else { phase="idle"; delivery="Không nghe thấy lời nói."; connection.close(); dictConnection=nil; return }
                let automatic=snapshot.insertAutomatically && !replay && !acousticCheck
                if snapshot.polish { phase="editing" }
                let modelAPI=ModelAPI(config:snapshot,key:key),entries=dictionary
                let output=await DictationFinalizer.finish(original:original,entries:entries,polish:snapshot.polish,automatically:automatic,
                    rewrite:{ text in
                        return try await modelAPI.polish(text,dictionary:entries)
                    },verify:{ try await modelAPI.preservesMeaning(original:$0,edited:$1) },
                    insert:{ [weak self] text in
                        guard let self,self.generation == current else { return false }
                        return await self.insertion.insert(text)
                    },fallbackCopy:(!acousticCheck && (!replay || copyReplayResult)) ? { [weak self] text in
                        guard let self,self.generation == current else { return false }
                        return self.insertion.copyFallback(text)
                    }:nil,completed:{ [weak self] in
                        guard let self,self.generation == current else { return }
                        self.hideHUD?()
                    })
                guard generation == current else { return }
                let final=output.text
                if !output.notice.isEmpty { error=output.notice }
                result=final; liveText=final
                delivery=output.inserted ? "Đã chèn vào \(insertion.targetName)" : (output.copied ? "Đã sao chép vào clipboard — Dán để dùng":"Kết quả sẵn sàng — Sao chép để dùng")
                if !replay && !acousticCheck {
                    history.insert(DictationRecord(original:original,edited:final,seconds:seconds,latency:Date().timeIntervalSince(finished),application:insertion.targetName),at:0)
                    try store.save(history,"dictations.json")
                }
                phase="idle"; connection.close(); dictConnection=nil
            } catch {
                guard generation == current else { return }
                self.error=error.localizedDescription; phase="idle"; connection.close(); dictConnection=nil
            }
        }
    }
    func replayAudio(_ url:URL,copyResult:Bool = false,startupDelayMilliseconds:Int = 0) async {
        guard phase == "idle",activeMeetingID == nil,!meetingStarting else { error="Dừng phiên đang hoạt động trước khi chạy audio thử."; return }
        replaying=true; error=""; pendingCorrection=nil; dictFrames=0; raw=""; result=""; liveText=""; delivery=""
        generation=UUID(); let current=generation
        startupAudio=StartupAudioBuffer(); streamReady=false; dictEnded=nil; micStartTask=nil; micRequest=nil
        dictStarted=ProcessInfo.processInfo.systemUptime; startupMetrics=AudioStartupMetrics()
        holding=true; releaseExpected=false; phase="preparing"; showHUD?(); phase="listening"
        do {
            let pcm=try ReplayInput.read(url)
            // Feed audio immediately, including when the gateway is deliberately delayed.
            startupTask=Task {
                do {
                    if startupDelayMilliseconds>0 { try await Task.sleep(nanoseconds:UInt64(min(startupDelayMilliseconds,30000))*1_000_000) }
                    try await prepare(warmText:false)
                    try Task.checkCancellation()
                    guard generation == current else { return }
                    let connection=StreamingConnection()
                    connection.onSegment={ [weak self] segment in guard let self,self.generation == current else { return }; self.liveText=segment.text }
                    do {
                        try await connection.open(api:api,purpose:"dictation",run:current.uuidString,sources:["dictation"],vocabulary:"")
                        try Task.checkCancellation()
                        guard generation == current else { connection.close(); return }
                        dictConnection=connection
                        try await flushStartupAudio(connection,current:current)
                    } catch { connection.close(); throw error }
                } catch {
                    guard generation == current else { return }
                    cancelDictation(); self.error=error.localizedDescription
                }
            }
            for offset in stride(from:0,to:pcm.count,by:3200) {
                try Task.checkCancellation()
                guard generation == current else { return }
                receiveDictation(pcm.subdata(in:offset..<min(offset+3200,pcm.count)))
                try await Task.sleep(nanoseconds:100_000_000)
            }
            endDictation(replay:true,copyReplayResult:copyResult)
            await pending?.value
        } catch {
            guard generation == current else { return }
            cancelDictation(); self.error=error.localizedDescription
        }
    }
    func cancelDictation(keepGate:Bool = false) {
        if phase == "translating" {
            selectionTranslationTask?.cancel(); selectionTranslationTask=nil
            generation=UUID(); translationInsertion.discardSelection()
            phase="idle"; liveText=""; hideHUD?(); hotkeys.enableEscape(false)
            return
        }
        selectionTranslationTask?.cancel(); selectionTranslationTask=nil; translationInsertion.discardSelection()
        if phase != "idle" { try? store.save(startupMetrics,"diagnostics/last-startup.json") }
        insertion.stopObservingCorrection()
        if !releaseExpected { holding=false }
        insertion.cancelDelivery()
        diagnostics.cancelCapture()
        let request=micRequest; request?.cancel(); micStartTask?.cancel(); startupTask?.cancel()
        firstAudioTask?.cancel(); firstAudioTask=nil
        microphoneReadiness.stop()
        generation=UUID(); pending?.cancel(); dictConnection?.close(); dictConnection=nil
        startupTask=nil; micStartTask=nil; micRequest=nil; startupAudio=StartupAudioBuffer(); streamReady=false
        phase="idle"; liveText=""; audioMeter.update(0)
        pendingCorrection=nil; hideHUD?()
        if !holding && !keepGate { router.gate.end(ProcessInfo.processInfo.systemUptime); markExclusion(begin:false,time:ProcessInfo.processInfo.systemUptime) }
        if activeMeetingID == nil || meetingPaused || !config.meetingMicrophone { Task { await capture.stopMic(owner:request?.id) } }
        hotkeys.enableEscape(false)
    }
    private func receiveDictation(_ pcm:Data,hostTime:Double? = nil) {
        guard phase == "preparing" || phase == "listening" || phase == "finalizing" else { return }
        guard !pcm.isEmpty else { return }
        if let hostTime,hostTime+Double(pcm.count/2)/16000 <= dictStarted || hostTime >= (dictEnded ?? .infinity) { return }
        let becameReady=microphoneReadiness.receive(generation,at:max(dictStarted,hostTime ?? ProcessInfo.processInfo.systemUptime),frames:pcm.count/2)
        if startupMetrics.firstAudioMilliseconds == nil {
            startupMetrics.firstAudioMilliseconds=max(0,(hostTime ?? ProcessInfo.processInfo.systemUptime)-dictStarted)*1000
            firstAudioTask?.cancel(); firstAudioTask=nil
            if !replaying {
                let metrics=startupMetrics,store=self.store
                Task.detached(priority:.utility) { try? store.save(metrics,"diagnostics/last-microphone-start.json") }
            }
        }
        startupMetrics.receivedFrames += pcm.count/2
        if becameReady,holding,phase == "preparing" { phase="listening" }
        if acousticCheck { onAcousticCheckPCM?(pcm) }
        diagnostics.append(pcm)
        if !streamReady {
            do { try startupAudio.append(pcm); startupMetrics.bufferedFrames += pcm.count/2 }
            catch { cancelDictation(); self.error=error.localizedDescription }
            return
        }
        guard let connection=dictConnection else { return }
        sendDictation(pcm,to:connection)
    }
    private func sendDictation(_ pcm:Data,to connection:StreamingConnection) {
        var offset=0
        while offset<pcm.count {
            let count=min(3200,pcm.count-offset)
            connection.send(pcm.subdata(in:offset..<offset+count),slot:0,startFrame:dictFrames)
            dictFrames += count/2; offset += count
            startupMetrics.sentFrames=dictFrames
        }
    }
    private func flushStartupAudio(_ connection:StreamingConnection,current:UUID) async throws {
        while generation == current,let chunk=startupAudio.take() {
            try Task.checkCancellation()
            sendDictation(chunk,to:connection)
            // Bound the WebSocket backlog even after a long reconnect. New samples stay buffered.
            try await connection.drainAudio()
        }
        guard generation == current else { throw CancellationError() }
        startupMetrics.streamReadyMilliseconds=max(0,ProcessInfo.processInfo.systemUptime-dictStarted)*1000
        streamReady=true
    }
    private func markExclusion(begin:Bool,time:Double) {
        micExcluded=begin || router.gate.isFailClosed
        guard let id=activeMeetingID else { return }
        let frame=max(0,Int(((time-meetingOrigin)*16000).rounded()))
        update(id) { meeting in
            if begin { meeting.exclusions.append(Exclusion(startFrame:frame,endFrame:nil)) }
            else if !meeting.exclusions.isEmpty { meeting.exclusions[meeting.exclusions.count-1].endFrame=frame }
        }
    }
    func saveCorrection() {
        guard let correction=pendingCorrection else { return }
        let updated=DictionaryLearning.applying(correction,to:dictionary)
        do {
            try store.save(updated,"dictionary.json")
            dictionary=updated; insertion.stopObservingCorrection(); pendingCorrection=nil
        } catch { self.error="Chưa lưu được từ điển: \(error.localizedDescription)" }
    }
    func dismissCorrection() { insertion.stopObservingCorrection(); pendingCorrection=nil }
    func saveDictionary() { do { try store.save(dictionary,"dictionary.json") } catch { self.error=error.localizedDescription } }
    func suggestCorrection(edited:String) { pendingCorrection=TextTools.correction(original:result,edited:edited) }
    func copy(_ string:String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(string,forType:.string) }
    func refreshApplications() { Task { do { applications=try await AudioCapture.applications() } catch { self.error=error.localizedDescription } } }

    func startMeeting() async {
        guard !acousticCheck else { error="Đây là phiên kiểm thử microphone riêng. Mở lại Lời bình thường để ghi cuộc họp."; return }
        guard !loadingMeetings else { error="Chờ mở xong bản ghi trước khi bắt đầu cuộc họp."; return }
        guard activeMeetingID == nil,!meetingStarting else { return }
        guard phase == "idle",!holding else { error="Kết thúc nhập giọng nói trước khi mở cuộc họp."; return }
        guard config.effectiveMeetingVocabulary.count<=1800 else { error="Thuật ngữ vượt 1.800 ký tự."; return }
        guard config.meetingMicrophone || config.meetingSystemAudio else { error="Chọn ít nhất một nguồn âm thanh."; return }
        meetingStarting=true; defer { meetingStarting=false }
        meetingAudioActivity.reset()
        do {
            if config.meetingMicrophone { guard await AudioCapture.microphonePermission() else { throw APIError.message("Cần quyền microphone hoặc tắt nguồn mic trong Cài đặt.") } }
            let sources=(config.meetingMicrophone ? ["mic"]:[])+(config.meetingSystemAudio ? ["system"]:[])
            var run=TranscriptionRun(model:config.asrModel,gatewayURL:config.gatewayURL,gatewayInstance:instance,vocabulary:config.effectiveMeetingVocabulary,textModel:config.textModel)
            run.language=config.effectiveMeetingLanguage
            var record=MeetingRecord(); record.sources=sources; record.systemApplication=config.systemApplication; record.runs=[run]; record.activeRunID=run.id
            remainingRecording = .seconds(config.effectiveMeetingLimit*60)
            meetingOrigin=ProcessInfo.processInfo.systemUptime
            router.gate.reset()
            let id=record.id
            let audio=try AudioArchive(directory:store.recordingURL(id).appendingPathComponent("audio"),origin:meetingOrigin)
            audio.onChunk = { [weak self] chunk in Task { @MainActor in self?.acceptChunk(id,chunk:chunk) } }
            audio.onLive = { [weak self] source,boundary,start,pcm in Task { @MainActor in self?.sendMeetingLive(id:id,source:source,boundary:boundary,start:start,pcm:pcm) } }
            audio.onError = { [weak self] message in Task { @MainActor in self?.error=message; await self?.pauseMeeting() } }
            archive=audio; meetings.insert(record,at:0); activeMeetingID=id; selectedMeetingID=id; meetingPaused=false
            try store.save(record,"recordings/\(id)/manifest.json")
            router.setArchive(audio,sources:sources)

            guard activeMeetingID == id,!meetingPaused else { return }
            scheduleMeetingLimit(remainingRecording)
            if config.meetingMicrophone {
                try await capture.startMic(uid:config.microphoneUID)
                guard activeMeetingID == id,!meetingPaused else { if activeMeetingID == nil && phase == "idle" { await capture.stopMic() }; return }
                update(id){$0.microphoneUID=capture.activeMicUID}
            }
            if config.meetingSystemAudio { try await capture.startSystem(application:config.systemApplication) }
            guard activeMeetingID == id,!meetingPaused else { if activeMeetingID == nil { await capture.stopSystem() }; return }
            error=""; section="meetings"
            Task { [weak self] in
                guard let self else { return }
                do {
                    try await self.prepare(warmText:false)
                    guard self.activeMeetingID == id,!self.meetingPaused else { return }
                    if let current=self.meetings.first(where:{$0.id == id}) { try await self.openMeetingStream(current) }
                } catch { self.error="Đang ghi trên Mac · Chờ nhận dạng" }
            }
        } catch {
            self.error=error.localizedDescription
            if let id=activeMeetingID { update(id){$0.state="interrupted"; $0.endedAt=Date()} }
            limitTask?.cancel(); limitTask=nil; limitDeadline=nil; limitPrompt=nil
            router.setArchive(nil); await archive?.stop(); archive=nil; activeMeetingID=nil; meetingConnection?.close(); meetingConnection=nil
            await capture.stopMic(); await capture.stopSystem()
        }
    }
    private func openMeetingStream(_ record:MeetingRecord) async throws {
        guard let run=record.activeRun else { return }
        var cfg=config; cfg.asrModel=run.model; cfg.meetingLanguage=run.language; cfg.gatewayURL=run.gatewayURL
        let generation=UUID(); meetingStreamGeneration=generation; meetingStreamChunks=[]
        cfg.meetingLanguage=run.language
        let health=try await ModelAPI(config:cfg,key:key).request("health",timeout:8)
        guard run.gatewayInstance.isEmpty || health["instanceID"] as? String == run.gatewayInstance else { throw APIError.message("Gateway khác bản ghi.") }
        guard run.language == "auto" || (health["meetingLanguages"] as? [String] ?? []).contains(run.language) else { throw APIError.message("Gateway chưa hỗ trợ English; audio đang lưu trên Mac.") }
        let connection=StreamingConnection()
        connection.onSegment = { [weak self] segment in
            guard let self,self.activeMeetingID == record.id,self.meetingStreamGeneration == generation else { return }
            if segment.isFinal { self.acceptSegment(record.id,run:run.id,segment:segment) }
            else { self.meetingLive[segment.source]=segment.text }
        }
        connection.onError = { [weak self] message in guard let self,self.meetingStreamGeneration == generation else { return }; self.error=message; self.meetingConnection?.close(); self.meetingConnection=nil; self.meetingStreamChunks=[] }
        try await connection.open(api:ModelAPI(config:cfg,key:key),purpose:"meeting",run:run.id,sources:record.sources,vocabulary:run.vocabulary)
        guard activeMeetingID == record.id,!meetingPaused,meetingStreamGeneration == generation else { connection.close(); return }
        meetingConnection=connection
    }
    private func sendMeetingLive(id:String,source:String,boundary:Int,start:Int,pcm:Data) {
        guard activeMeetingID == id,let index=meeting?.sources.firstIndex(of:source),let connection=meetingConnection else { return }
        let owner="\(source)_\(boundary)"
        if start == boundary { meetingStreamChunks.insert(owner) }
        guard meetingStreamChunks.contains(owner) else { return }
        var offset=0
        while offset<pcm.count {
            let count=min(3200,pcm.count-offset)
            connection.send(pcm.subdata(in:offset..<offset+count),slot:index,startFrame:start+offset/2)
            offset += count
        }
    }
    private func acceptChunk(_ id:String,chunk:AudioChunk) {
        guard meetings.contains(where:{$0.id == id}) else { return }
        meetingChunkQueuedAt[id+chunk.id]=ProcessInfo.processInfo.systemUptime
        update(id) { record in
            if !record.chunks.contains(where:{$0.id == chunk.id}) { record.chunks.append(chunk) }
            record.durationFrames=max(record.durationFrames,chunk.startFrame+chunk.frameCount)
            for i in record.runs.indices {
                if record.runs[i].segments.contains(where:{$0.source == chunk.source && $0.startFrame == chunk.startFrame && $0.endFrame == chunk.startFrame+chunk.frameCount && $0.isFinal}) {
                    if !record.runs[i].completedChunks.contains(chunk.id) { record.runs[i].completedChunks.append(chunk.id) }
                }
            }
        }
    }
    private func acceptSegment(_ id:String,run:String,segment:TranscriptSegment) {
        update(id) { record in
            guard let i=record.runs.firstIndex(where:{$0.id == run}) else { return }
            if let existing=record.runs[i].segments.firstIndex(where:{$0.id == segment.id}) {
                if record.runs[i].segments[existing].beforeManualEdit != nil { return }
                if record.runs[i].segments[existing].isFinal && (!segment.isFinal || record.runs[i].segments[existing].revision > segment.revision) { return }
                record.runs[i].segments[existing]=segment
            } else { record.runs[i].segments.append(segment) }
            if segment.isFinal,let chunk=record.chunks.first(where:{$0.source == segment.source && $0.startFrame == segment.startFrame && $0.startFrame+$0.frameCount == segment.endFrame}),!record.runs[i].completedChunks.contains(chunk.id) {
                record.runs[i].completedChunks.append(chunk.id)
            }
        }
        meetingLive[segment.source]=""
    }
    func editMeetingSegment(_ id:String,runID:String,original:TranscriptSegment,text:String?,undo:Bool = false) {
        update(id) { record in
            guard let i=record.runs.firstIndex(where:{$0.id == runID}),
                  let j=record.runs[i].segments.firstIndex(where:{$0.id == original.id}),
                  record.runs[i].segments[j] == original else { return }
            var next=original
            if undo {
                guard let data=original.beforeManualEdit,let prior=try? JSONDecoder().decode(TranscriptSegment.self,from:data) else { return }
                next=prior
            } else {
                next.beforeManualEdit=original.beforeManualEdit ?? (try? JSONEncoder().encode(original))
                next.text=(text ?? "").trimmingCharacters(in:.whitespacesAndNewlines)
                next.quality=next.text.isEmpty ? "silence":"accepted"
                next.qualityReason=nil; next.contextChecked=true
            }
            next.revision=original.revision+1
            record.runs[i].segments[j]=next
            record.runs[i].translations.removeValue(forKey:original.id)
            record.runs[i].notes=record.runs[i].displayedNoteBlocks.reduce(MeetingNotes()) { $0.appending($1.notes) }
        }
    }
    func recoverMicrophone() async {
        guard (activeMeetingID != nil && !meetingPaused) || phase == "listening" else { micUnavailable=false; return }
        do { await capture.stopMic(); try await capture.startMic(uid:config.microphoneUID); micUnavailable=false; error=""
            if let id=activeMeetingID { let change=MicrophoneChange(frame:max(0,Int((ProcessInfo.processInfo.systemUptime-meetingOrigin)*16000)),deviceUID:capture.activeMicUID); update(id){$0.microphoneChanges=($0.microphoneChanges ?? [])+[change]} }
        }
        catch { self.error=error.localizedDescription }
    }
    func scheduleMeetingLimit(_ duration:Duration,grace:Duration = .seconds(60)) {
        guard let id=activeMeetingID,!meetingPaused else { return }
        limitTask?.cancel()
        let deadline=ContinuousClock.now.advanced(by:duration)
        limitDeadline=deadline
        limitTask=Task { [weak self] in
            do { try await Task.sleep(until:deadline,clock:.continuous) } catch { return }
            guard let self,self.activeMeetingID == id,!self.meetingPaused,self.limitDeadline == deadline else { return }
            self.limitTask=nil
            self.limitDeadline=nil
            self.remainingRecording = .zero
            let prompt=MeetingLimitPrompt(meetingID:id,deadline:Date().addingTimeInterval(Double(grace.components.seconds)))
            self.limitPrompt=prompt
            self.limitTask=Task { [weak self] in
                do { try await Task.sleep(for:grace) } catch { return }
                guard let self,self.limitPrompt?.id == prompt.id else { return }
                self.limitTask=nil
                await self.resolveLimit(prompt,extend:false)
            }
            await self.pauseMeeting()
        }
    }
    func resolveLimit(_ prompt:MeetingLimitPrompt,extend:Bool) async {
        guard limitPrompt?.id == prompt.id,activeMeetingID == prompt.meetingID else { return }
        if extend && Date()<prompt.deadline {
            guard phase == "idle",!holding,!meetingStarting else { return }
            limitTask?.cancel(); limitTask=nil
            remainingRecording = .seconds(30*60)
            limitPrompt=nil
            await resumeMeeting()
        } else {
            await stopMeeting()
        }
    }
    func pauseMeeting() async {
        if let pauseTask { await pauseTask.value; return }
        guard let id=activeMeetingID,!meetingPaused else { return }
        if let deadline=limitDeadline {
            remainingRecording=max(.zero,ContinuousClock.now.duration(to:deadline))
            limitDeadline=nil
            limitTask?.cancel(); limitTask=nil
        }
        meetingPaused=true
        let atLimit=limitPrompt != nil
        let task=Task { @MainActor in
            if !isDictating { await capture.stopMic() }
            await capture.stopSystem(); await router.drain(); router.setArchive(nil); await archive?.flush()
            if let connection=meetingConnection {
                // At the deadline the archive queue owns any unconfirmed tail, even when offline.
                if !atLimit { _ = try? await connection.finish() }
                connection.close()
                meetingConnection=nil
            }
            if activeMeetingID == id { update(id){$0.state="paused"} }
            pauseTask=nil
        }
        pauseTask=task
        await task.value
    }
    func resumeMeeting() async {
        if let pauseTask { await pauseTask.value }
        guard let record=meeting,meetingPaused,limitPrompt == nil,stopTask == nil,!meetingStarting else { return }
        guard phase == "idle",!holding else { error="Thả phím nói trước khi tiếp tục cuộc họp."; return }
        meetingStarting=true; defer { meetingStarting=false }
        do {
            meetingAudioActivity.reset()
            router.gate.reset(); micExcluded=false; holding=false

            guard activeMeetingID == record.id,stopTask == nil else { meetingConnection?.close(); meetingConnection=nil; return }
            router.setArchive(archive,sources:record.sources)
            meetingPaused=false
            scheduleMeetingLimit(remainingRecording)
            if config.meetingMicrophone { try await capture.startMic(uid:config.microphoneUID) }
            guard activeMeetingID == record.id,!meetingPaused else { if !isDictating { await capture.stopMic() }; return }
            if config.meetingSystemAudio { try await capture.startSystem(application:config.systemApplication) }
            guard activeMeetingID == record.id,!meetingPaused else { await capture.stopSystem(); return }
            update(record.id){$0.state="recording"}; error=""
            Task { try? await self.openMeetingStream(record) }
        } catch { await pauseMeeting(); self.error=error.localizedDescription }
    }
    func stopMeeting() async {
        if let stopTask { await stopTask.value; return }
        guard let id=activeMeetingID else { return }
        limitTask?.cancel(); limitTask=nil; limitDeadline=nil; limitPrompt=nil
        let task=Task { @MainActor in
            await pauseMeeting(); await archive?.stop(); archive=nil
            update(id){$0.state="completed"; $0.endedAt=Date()}
            activeMeetingID=nil; meetingPaused=false; meetingLive=[:]
            stopTask=nil
            Task { await summarize(id) }
        }
        stopTask=task
        await task.value
    }
    private func tick() {
        refreshCommandShortcut()
        guard !loadingMeetings else { return }
        if let id=activeMeetingID,!meetingPaused {
            if let i=meetings.firstIndex(where:{$0.id == id}) { meetings[i].durationFrames=max(meetings[i].durationFrames,Int((ProcessInfo.processInfo.systemUptime-meetingOrigin)*16000)) }
            if Date().timeIntervalSince(lastSummary)>20,!summaryBusy,!translationBusy,phase == "idle" { lastSummary=Date(); summaryTask=Task { await summarize(id) } }
        }
        if activeMeetingID == nil,!summaryBusy,!translationBusy,phase == "idle",Date().timeIntervalSince(lastSummary)>20,
           let record=meetings.first(where:{ record in
               guard let run=record.activeRun else { return false }
                return run.segments.contains{ $0.usableForNotes && !run.notesSegmentKeys.contains("\($0.id):\($0.revision)") }
           }) {
            lastSummary=Date(); summaryTask=Task { await summarize(record.id) }
        }
        if retryTask == nil,phase == "idle",!key.isEmpty,Date() >= nextRetry {
            retryTask=Task { await processQueue(); retryTask=nil }
        }
        if translationTask == nil,!summaryBusy,phase == "idle",!key.isEmpty,Date() >= nextTranslationRetry {
            translationTask=Task { await translatePendingMeeting(); translationTask=nil }
        }
        if qualityTask == nil,phase == "idle",!key.isEmpty,Date() >= nextQualityCheck {
            qualityTask=Task(priority:.background) {
                defer { qualityTask=nil }
                await recheckUncertain()
            }
        }
    }
    private func translatePendingMeeting() async {
        let visibleID=section == "meetings" ? (selectedMeetingID ?? meetings.first?.id):nil
        let candidates=meetings.filter { $0.id == activeMeetingID || $0.id == visibleID }.sorted { a,b in
            let aRank=a.id == activeMeetingID ? 0:(a.id == selectedMeetingID ? 1:2)
            let bRank=b.id == activeMeetingID ? 0:(b.id == selectedMeetingID ? 1:2)
            return aRank == bRank ? a.date>b.date:aRank<bRank
        }
        guard let record=candidates.first(where:{$0.activeRun?.pendingTranslations.isEmpty == false}),let run=record.activeRun else { return }
        translationBusy=true; defer { translationBusy=false; translatingSegmentIDs=[] }
        do {
            var cfg=config; cfg.gatewayURL=run.gatewayURL; cfg.textModel=run.textModel
            let source=Array(run.pendingTranslations.prefix(4))
            translatingSegmentIDs=Set(source.map(\.id))
            let translated=try await ModelAPI(config:cfg,key:key).translateMeeting(source)
            try Task.checkCancellation()
            guard !translated.isEmpty else { throw APIError.message("Chưa có bản dịch.") }
            update(record.id) { current in
                guard let i=current.runs.firstIndex(where:{$0.id == run.id}) else { return }
                for value in translated {
                    if let segment=current.runs[i].segments.first(where:{$0.id == value.segmentID}),value.matches(segment) {
                        current.runs[i].translations[value.segmentID]=value
                    }
                }
            }
            translationFailures=0; translationNotice=""; nextTranslationRetry = .distantPast
        } catch is CancellationError {}
        catch {
            translationFailures += 1
            nextTranslationRetry=Date().addingTimeInterval(min(30,pow(2,Double(min(translationFailures,5)))))
            translationNotice="Bản dịch đang chờ thử lại. Lời gốc và audio vẫn được giữ."
        }
    }
    private func processQueue() async {
        for record in meetings {
            for run in record.runs where run.state == "active" || run.state == "staging" {
                // Streaming owns the active run until disconnect or final drain.

                let completed=Set(run.completedChunks)
                for chunk in record.chunks where !completed.contains(chunk.id) {
                    if record.id == activeMeetingID,meetingConnection != nil,run.id == record.activeRunID,meetingStreamChunks.contains(chunk.id) { continue }
                    if phase != "idle" || Task.isCancelled { return }
                    let job=record.id+run.id+chunk.id
                    guard !busyChunks.contains(job) else { continue }; busyChunks.insert(job)
                    defer { busyChunks.remove(job) }
                    do {
                        var cfg=config; cfg.gatewayURL=run.gatewayURL; cfg.asrModel=run.model; cfg.meetingLanguage=run.language
                        let client=ModelAPI(config:cfg,key:key)
                        if run.gatewayURL == config.gatewayURL { try await tunnel.connect(config:config) }
                        let actual=try await client.health()
                        if run.language == "en" {
                            let capabilities=try await client.request("health",timeout:8)
                            guard (capabilities["meetingLanguages"] as? [String] ?? []).contains("en") else { throw APIError.message("Gateway chưa hỗ trợ English.") }
                        }
                        if !run.gatewayInstance.isEmpty,actual != run.gatewayInstance { throw APIError.message("Gateway khác bản ghi; chưa gửi lại audio.") }
                        let segments=try await client.transcribe(file:store.recordingURL(record.id).appendingPathComponent("audio/"+chunk.filename),runID:run.id,source:chunk.source,start:chunk.startFrame,model:run.model,vocabulary:run.vocabulary,exclusions:record.exclusions)
                        try Task.checkCancellation()
                        retryFailures=0
                        guard !segments.isEmpty else { throw APIError.message("Gateway chưa trả final cho đoạn audio.") }
                        guard meetings.contains(where:{$0.id == record.id}) else { continue }
                        for segment in segments { acceptSegment(record.id,run:run.id,segment:segment) }
                        update(record.id) { current in
                            guard let i=current.runs.firstIndex(where:{$0.id == run.id}) else { return }
                            if current.runs[i].gatewayInstance.isEmpty { current.runs[i].gatewayInstance=actual }
                            if !current.runs[i].completedChunks.contains(chunk.id) { current.runs[i].completedChunks.append(chunk.id) }
                            if current.runs[i].state == "staging",current.chunks.allSatisfy({ current.runs[i].completedChunks.contains($0.id) }) {
                                for old in current.runs.indices where old != i && current.runs[old].state == "active" { current.runs[old].state="archived" }
                                current.runs[i].state="active"; current.activeRunID=run.id
                            }
                        }
                    } catch { retryFailures += 1; nextRetry=Date().addingTimeInterval(min(60,pow(2,Double(min(retryFailures,6))))); if record.id == activeMeetingID { self.error="Đang lưu audio cục bộ; transcript chờ kết nối lại." }; return }
                }
            }
        }
    }
    // Single owner for context repair. Never hold up new chunks or stream completion.
    private func recheckUncertain() async {
        let records=meetings.filter { $0.id == activeMeetingID || (activeMeetingID == nil && ($0.endedAt.map { Date().timeIntervalSince($0)<300 } ?? false)) }
        for record in records {
            for run in record.runs where run.state == "active" || run.state == "staging" {
                for original in run.segments where original.isUncertain && original.contextChecked != true {
                    guard phase == "idle",!Task.isCancelled else { return }
                    guard let chunk=record.chunks.first(where:{$0.source == original.source && $0.startFrame == original.startFrame && $0.startFrame+$0.frameCount == original.endFrame}) else { continue }
                    let audio=store.recordingURL(record.id).appendingPathComponent("audio")
                    do {
                        let context=try await Task.detached(priority:.background) {
                            try MeetingAudioContext.build(record:record,target:chunk,directory:audio)
                        }.value
                        guard let context else { continue }
                        if record.state == "recording",context.pcm.count/2-context.targetOffsetFrames-chunk.frameCount < 160000 { continue }
                        guard phase == "idle",!Task.isCancelled else { return }
                        var cfg=config; cfg.gatewayURL=run.gatewayURL; cfg.asrModel=run.model; cfg.meetingLanguage=run.language
                        let client=ModelAPI(config:cfg,key:key)
                        if run.gatewayURL == config.gatewayURL { try await tunnel.connect(config:cfg) }
                        let health=try await client.request("health",timeout:8)
                        guard health["protocolVersion"] as? Int == 1,let instance=health["instanceID"] as? String,
                              run.gatewayInstance.isEmpty || instance == run.gatewayInstance,
                              (health["asrQualityVersion"] as? Int ?? 0)>=2 else { nextQualityCheck=Date().addingTimeInterval(30); return }
                        guard phase == "idle",!Task.isCancelled else { return }
                        let values=try await client.transcribe(file:audio.appendingPathComponent(chunk.filename),runID:run.id,
                            source:chunk.source,start:chunk.startFrame,model:run.model,vocabulary:run.vocabulary,exclusions:record.exclusions,context:context)
                        try Task.checkCancellation()
                        guard let result=values.first(where:{$0.id == original.id && $0.runID == run.id && $0.source == original.source && $0.startFrame == original.startFrame && $0.endFrame == original.endFrame && $0.isFinal}),
                              let current=meetings.first(where:{$0.id == record.id})?.runs.first(where:{$0.id == run.id}),
                              current.state == "active" || current.state == "staging",
                              let index=current.segments.firstIndex(where:{$0.id == original.id}),
                              let checked=current.segments[index].applyingContext(result,original:original) else { return }
                        update(record.id) { item in
                            guard let i=item.runs.firstIndex(where:{$0.id == run.id}) else { return }
                            item.runs[i].segments[index]=checked
                        }
                    } catch { nextQualityCheck=Date().addingTimeInterval(30) }
                    return
                }
            }
        }
        nextQualityCheck=Date().addingTimeInterval(3)
    }
    func summarize(_ id:String) async {
        guard !summaryBusy,phase == "idle",let record=meetings.first(where:{$0.id == id}),var run=record.activeRun,
              run.segments.contains(where:{$0.usableForNotes && !run.notesSegmentKeys.contains("\($0.id):\($0.revision)")}) else { return }
        summaryBusy=true; summaryRunID=run.id
        defer { summaryBusy=false; summaryRunID=nil }
        guard phase == "idle",let latest=meetings.first(where:{$0.id == id})?.activeRun,latest.id == run.id else { return }
        run=latest
        do {
            var cfg=config; cfg.gatewayURL=run.gatewayURL; cfg.textModel=run.textModel
            let (notes,processed)=try await ModelAPI(config:cfg,key:key).summarize(run)
            update(id) { record in
                guard let i=record.runs.firstIndex(where:{$0.id == run.id}) else { return }
                record.runs[i].appendNotes(notes,processed:processed)
            }
        } catch { self.error="Ghi chú chưa cập nhật được; transcript và audio vẫn được giữ." }
    }
    func retranscribe(_ id:String) {
        guard let record=meetings.first(where:{$0.id == id}),id != activeMeetingID else { error="Kết thúc cuộc họp trước khi nhận dạng lại."; return }
        guard !record.chunks.isEmpty else { error="Cuộc họp này chưa có audio để nhận dạng lại."; return }
        guard !record.runs.contains(where:{$0.state == "staging"}) else { return }
        var run=TranscriptionRun(model:config.asrModel,gatewayURL:config.gatewayURL,gatewayInstance:instance,vocabulary:config.effectiveMeetingVocabulary,textModel:config.textModel); run.language=config.effectiveMeetingLanguage; run.state="staging"
        update(id){$0.runs.append(run)}
    }
    func cancelRetranscription(_ id:String) { update(id){record in for i in record.runs.indices where record.runs[i].state == "staging" { record.runs[i].state="cancelled" } } }
    func deleteMeeting(_ id:String) {
        guard id != activeMeetingID else { error="Kết thúc cuộc họp trước khi xóa."; return }
        retryTask?.cancel(); qualityTask?.cancel(); summaryTask?.cancel()
        meetings.removeAll{$0.id == id}
        do { try FileManager.default.removeItem(at:store.recordingURL(id)) } catch { self.error=error.localizedDescription }
    }
    func update(_ id:String,_ block:(inout MeetingRecord)->Void) {
        guard let i=meetings.firstIndex(where:{$0.id == id}) else { return }
        block(&meetings[i])
        do { try store.save(meetings[i],"recordings/\(id)/manifest.json") } catch { self.error="Không lưu được metadata: \(error.localizedDescription)" }
    }
    private func loadMeetings() {
        loadingMeetings=true
        let root=store.root
        Task {
            let recovered=await Task.detached(priority:.utility) { MeetingRecovery.load(root:root) }.value
            meetings=recovered
            loadingMeetings=false
        }
    }
}
