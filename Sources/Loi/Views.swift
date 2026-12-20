import SwiftUI
import AppKit
import AVFoundation
import ServiceManagement

// Avoid the SDK 27 State macro overload; use the supported property-wrapper type.
typealias ViewState<Value> = SwiftUI.State<Value>

struct Card<Content:View>:View {
    @Environment(\.loiTheme) private var theme
    let compact:Bool
    let content:Content
    init(compact:Bool = false,@ViewBuilder content:()->Content) { self.compact=compact; self.content=content() }
    var body:some View {
        content.padding(.horizontal,compact ? 16:22).padding(.vertical,compact ? 12:22)
            .frame(maxWidth:.infinity,alignment:.leading)
            .background(.white,in:RoundedRectangle(cornerRadius:compact ? 12:14))
            .overlay(RoundedRectangle(cornerRadius:compact ? 12:14).stroke(theme.accent.opacity(0.10)))
    }
}
struct MainView:View {
    @Environment(\.loiTheme) private var theme
    @EnvironmentObject var state:AppState
    var body:some View {
        HStack(spacing:0) {
            sidebar.frame(width:64)
            Divider()
            VStack(spacing:0) {
                if !state.error.isEmpty {
                    HStack(alignment:.top) { Image(systemName:"exclamationmark.triangle"); Text(state.error).font(.callout); Spacer(); Button { state.error="" } label:{Image(systemName:"xmark")} }.padding(12).background(Color.orange.opacity(0.10))
                }
                if state.section == "meetings" { MeetingView().padding(18) }
                else { ScrollView { content.padding(30).frame(maxWidth:1120) } }
            }.frame(maxWidth:.infinity,maxHeight:.infinity).background(theme.canvas)
        }.tint(theme.accent).frame(minWidth:980,minHeight:650)
    }
    var sidebar:some View {
        VStack(spacing:12) {
            if let logo=LoiBrand.appIcon { Image(nsImage:logo).resizable().frame(width:32,height:32).padding(.bottom,12).accessibilityHidden(true) }
            railNav("dictation","Nhập giọng nói","mic")
            railNav("meetings","Cuộc họp","person.2.wave.2")
            railNav("history","Lịch sử","clock")
            railNav("dictionary","Từ điển cá nhân","book")
            Spacer()
            railNav("settings","Cài đặt","gearshape")
        }.padding(.vertical,20).frame(maxWidth:.infinity,maxHeight:.infinity).background(theme.sidebar)
    }
    func railNav(_ id:String,_ title:String,_ icon:String)->some View {
        Button { state.section=id } label:{
            Image(systemName:icon).font(.system(size:18)).frame(width:42,height:40)
                .background(state.section == id ? theme.accent.opacity(0.14):.clear,in:RoundedRectangle(cornerRadius:10))
        }.buttonStyle(.plain).help(title).accessibilityLabel(title)
    }
    @ViewBuilder var content:some View {
        switch state.section {
        case "meetings":MeetingView()
        case "dictionary":DictionaryView()
        case "history":HistoryView()
        case "settings":SettingsView()
        default:DictationView()
        }
    }
}
struct PageTitle:View {
    @Environment(\.loiTheme) private var theme
    let title:String; let subtitle:String
    var bottomSpacing:CGFloat=18
    var body:some View { VStack(alignment:.leading,spacing:8) { Text(title).font(.system(size:28,weight:.semibold)); Text(subtitle).foregroundStyle(theme.muted) }.frame(maxWidth:.infinity,alignment:.leading).padding(.bottom,bottomSpacing) }
}
struct DictationView:View {
    @Environment(\.loiTheme) private var theme
    @EnvironmentObject var state:AppState
    @ViewState private var edited=""
    @ViewState private var correctionTask:Task<Void,Never>?
    var body:some View {
        VStack(alignment:.leading,spacing:20) {
            PageTitle(title:"Nhập giọng nói",subtitle:"Nói tự nhiên. Lời viết lại rõ ràng, giữ đúng ý của bạn.")
            if state.config.effectiveDictationTrigger.keyCode != nil,!state.commandShortcutReady,!state.replaying {
                HStack {
                    Label("Cho phép Accessibility để bấm Command từ ứng dụng khác và tự chèn chữ.",systemImage:"keyboard")
                    Spacer(); Button("Cấp quyền") { InsertionService.requestPermission() }
                }.padding(14).background(theme.accent.opacity(0.07),in:RoundedRectangle(cornerRadius:10))
            }

            Card {
                VStack(spacing:18) {
                    HStack { Label("Tiếng Việt + English",systemImage:"globe"); Spacer(); Text(state.status).font(.caption).foregroundStyle(theme.muted) }
                    Image(systemName:"mic").font(.system(size:30)).foregroundStyle(theme.accent).padding(20).background(theme.accent.opacity(0.07),in:RoundedRectangle(cornerRadius:22))
                    Text(state.phaseTitle).font(.title2.weight(.medium))
                    if let warning=state.loadWarning { Label("máy chủ · "+warning,systemImage:"exclamationmark.triangle.fill").font(.callout).foregroundStyle(theme.accent) }
                    if state.replaying { Label("Đang thử bằng file audio — không mở mic hoặc chèn ra app khác",systemImage:"testtube.2").font(.caption).foregroundStyle(theme.muted) }
                    if !state.liveText.isEmpty { Text(state.liveText).font(.title3).textSelection(.enabled).frame(maxWidth:.infinity) }
                    Button(state.isDictating ? "Dừng nói":"Bắt đầu nói") { state.toggleDictation() }.buttonStyle(.borderedProminent).controlSize(.large).disabled(!state.isDictating && state.phase != "idle")
                    Text(state.dictationShortcutHint).font(.caption).foregroundStyle(theme.muted)
                    Divider()
                    HStack(alignment:.top,spacing:24) {
                        InputField("Cách viết") {
                            Picker("Cách viết",selection:$state.config.polish) { Text("Viết tự nhiên").tag(true); Text("Chép nguyên lời").tag(false) }.pickerStyle(.segmented).labelsHidden().controlSize(.large).frame(minHeight:36)
                        }
                        InputField("Microphone") { microphonePicker(state:state).labelsHidden() }
                    }
                }.frame(maxWidth:.infinity)
            }
            if !state.result.isEmpty {
                Card {
                    VStack(alignment:.leading,spacing:12) {
                        HStack { Text("Kết quả gần nhất").font(.headline); Spacer(); Text(state.delivery).font(.caption).foregroundStyle(theme.muted) }
                        LoiTextEditor(text:$edited,label:"Kết quả gần nhất",height:160)
                        HStack { Button("Sao chép",systemImage:"doc.on.doc") { state.copy(edited) }; Button("Ghi nhớ cách sửa",systemImage:"book") { state.suggestCorrection(edited:edited) } }
                        DisclosureGroup("Bản nhận dạng gốc") { Text(state.raw).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(.top,8) }
                    }
                }
            }
            if state.pendingCorrection != nil { Card { CorrectionActions() } }
            DiagnosticView(runner:state.diagnostics,busy:state.phase != "idle")
            Label("AI xử lý trên máy chủ. Lịch sử và từ điển ở trên Mac.",systemImage:"lock.shield").font(.caption).foregroundStyle(theme.muted)
        }.onChange(of:state.result) { value in edited=value }
            .onAppear { edited=state.result }
            .onChange(of:edited) { value in
                correctionTask?.cancel()
                guard !state.result.isEmpty,value != state.result else { return }
                correctionTask=Task { try? await Task.sleep(nanoseconds:1_200_000_000); if !Task.isCancelled { state.suggestCorrection(edited:value) } }
            }
            .onChange(of:state.config.polish) { _ in state.saveConfiguration() }
    }
}
@MainActor func microphonePicker(state:AppState)->some View {
    Picker("Microphone",selection:Binding(get:{state.config.microphoneUID},set:{state.config.microphoneUID=$0; state.saveConfiguration()})) {
        Text("Mặc định macOS").tag("")
        ForEach(state.devices) { Text($0.name).tag($0.id) }
    }.controlSize(.large).frame(minHeight:36).disabled(state.activeMeetingID != nil || state.meetingStarting || state.phase != "idle")
}
struct HUDView:View {
    let warningText:String?
    @Environment(\.loiTheme) private var theme
    @EnvironmentObject var state:AppState
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack(spacing:10) {
                Image(systemName:state.phase == "translating" ? "character.bubble":"mic").font(.system(size:18)).foregroundStyle(Color(nsColor:theme.wave))
                    .frame(width:18,height:24).accessibilityHidden(true)
                Text(state.phase == "listening" ? "Đang nghe bạn nói":state.phaseTitle)
                    .font(.system(size:13,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.85)
                    .frame(maxWidth:.infinity,alignment:.leading)
                if state.phase == "translating" {
                    ProgressView().controlSize(.small).tint(.white).frame(width:40,height:24)
                } else {
                    LiveVoiceMeter(meter:state.audioMeter,listening:state.phase == "listening",color:theme.wave)
                        .frame(width:40,height:24).allowsHitTesting(false)
                }
                Button { state.cancelDictation(); state.hideHUD?() } label:{
                    Image(systemName:"xmark").font(.system(size:11,weight:.medium))
                        .foregroundStyle(.white.opacity(0.5)).frame(width:24,height:24).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Hủy nhập giọng nói").help("Hủy nhập giọng nói")
            }.frame(height:24)
            if !state.liveText.isEmpty {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal,showsIndicators:false) { HStack(spacing:0) { Text(state.liveText).font(.system(size:12)).foregroundStyle(.white.opacity(0.72)); Color.clear.frame(width:1,height:1).id("end") } }
                        .frame(height:16).padding(.leading,28)
                        .onChange(of:state.liveText) { _ in proxy.scrollTo("end",anchor:.trailing) }.onAppear { proxy.scrollTo("end",anchor:.trailing) }
                }
            }
            if let warning=warningText {
                Label("máy chủ · "+warning,systemImage:"exclamationmark.triangle.fill")
                    .font(.system(size:12,weight:.medium)).foregroundStyle(.yellow)
                    .lineLimit(1).minimumScaleFactor(0.85).frame(height:16)
            }
            if state.micExcluded { Text("Mic đang được loại khỏi bản ghi cuộc họp").font(.caption2).foregroundStyle(.white.opacity(0.65)) }
        }.fixedSize(horizontal:false,vertical:true).padding(.horizontal,15).padding(.vertical,12).foregroundStyle(Color.white.opacity(0.94)).frame(width:HUDLayout.width,alignment:.leading)
            .background(theme.hud,in:RoundedRectangle(cornerRadius:24)).overlay(RoundedRectangle(cornerRadius:24).stroke(.white.opacity(0.08)))
    }
}
struct CorrectionActions:View {
    @EnvironmentObject var state:AppState
    @Environment(\.loiTheme) private var theme
    var body:some View {
        if let correction=state.pendingCorrection {
            VStack(alignment:.leading,spacing:12) {
                Label("Ghi nhớ cách viết?",systemImage:"book.closed").font(.system(size:13,weight:.semibold))
                HStack(alignment:.center,spacing:9) {
                    Text(correction.original).foregroundStyle(theme.muted)
                    Image(systemName:"arrow.right").font(.caption).foregroundStyle(theme.muted)
                    Text(correction.replacement).fontWeight(.semibold)
                }.font(.system(size:14)).lineLimit(2).frame(maxWidth:.infinity,alignment:.leading)
                HStack {
                    Button("Bỏ qua") { state.dismissCorrection() }.buttonStyle(.plain).foregroundStyle(theme.muted)
                    Spacer()
                    Button("Lưu từ điển") { state.saveCorrection() }.buttonStyle(.borderedProminent)
                }.controlSize(.small)
                Text("Chỉ lưu cặp từ này khi bạn đồng ý.").font(.system(size:10)).foregroundStyle(theme.muted)
            }
        }
    }
}
struct CorrectionSuggestionView:View {
    @Environment(\.loiTheme) private var theme
    var body:some View {
        CorrectionActions().padding(18).frame(width:344,height:166,alignment:.topLeading)
            .background(theme.canvas,in:RoundedRectangle(cornerRadius:18))
            .overlay(RoundedRectangle(cornerRadius:18).stroke(theme.accent.opacity(0.18)))
    }
}
struct DictionaryView:View {
    @Environment(\.loiTheme) private var theme
    @EnvironmentObject var state:AppState
    @ViewState private var query=""
    @ViewState private var canonical=""
    @ViewState private var aliases=""
    @ViewState private var editing:UUID?
    var body:some View {
        LazyVStack(alignment:.leading,spacing:18) {
            PageTitle(title:"Từ điển cá nhân",subtitle:"Cách viết chuẩn cho thuật ngữ và tên riêng bạn thường dùng.")
            if state.pendingCorrection != nil { Card { CorrectionActions() } }
            Card {
                VStack(alignment:.leading,spacing:20) {
                    Text(editing == nil ? "Thêm cách viết":"Chỉnh sửa từ").font(.headline)
                    InputField("Cách viết chuẩn") {
                        TextField("Ví dụ: TypeScript, Tailwind",text:$canonical).loiInput().accessibilityLabel("Cách viết chuẩn")
                    }
                    InputField("Các cách thường nhận sai",hint:"Phân cách bằng dấu phẩy. Lời sẽ thay bằng cách viết chuẩn ở trên.") {
                        TextField("Ví dụ: tai scrip, type script",text:$aliases,axis:.vertical).lineLimit(1...3).loiInput().accessibilityLabel("Các cách thường nhận sai")
                    }
                    HStack {
                        Button(editing == nil ? "Thêm từ":"Lưu thay đổi") {
                            let word=canonical.trimmingCharacters(in:.whitespacesAndNewlines)
                            guard !word.isEmpty else { return }
                            let list=aliases.split(separator:",").map{$0.trimmingCharacters(in:.whitespacesAndNewlines)}.filter{!$0.isEmpty}
                            if let id=editing,let index=state.dictionary.firstIndex(where:{$0.id == id}) { state.dictionary[index].canonical=word; state.dictionary[index].aliases=list }
                            else { state.dictionary.append(DictionaryEntry(canonical:word,aliases:list)) }
                            state.saveDictionary(); canonical=""; aliases=""; editing=nil
                        }.buttonStyle(.borderedProminent).controlSize(.large)
                            .disabled(canonical.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                        if editing != nil { Button("Hủy") { editing=nil; canonical=""; aliases="" } }
                        Spacer(); Button("Xuất từ điển") { exportData(try? JSONEncoder().encode(state.dictionary),name:"loi-dictionary.json") }
                    }
                }
            }
            TextField("Tìm từ hoặc cách nhận sai…",text:$query).loiInput().accessibilityLabel("Tìm từ điển")
            ForEach(state.dictionary.filter { query.isEmpty || $0.canonical.localizedCaseInsensitiveContains(query) || $0.aliases.joined(separator:" ").localizedCaseInsensitiveContains(query) }) { entry in
                Card {
                    HStack {
                        VStack(alignment:.leading,spacing:6) { Text(entry.canonical).font(.headline); Text(entry.aliases.joined(separator:", ")).foregroundStyle(theme.muted) }
                        Spacer()
                        Toggle("Áp dụng",isOn:Binding(get:{entry.enabled},set:{ value in if let i=state.dictionary.firstIndex(where:{$0.id == entry.id}) { state.dictionary[i].enabled=value; state.saveDictionary() } })).toggleStyle(.switch)
                        Button("Sửa") { editing=entry.id; canonical=entry.canonical; aliases=entry.aliases.joined(separator:", ") }
                        Button(role:.destructive) { state.dictionary.removeAll{$0.id == entry.id}; state.saveDictionary() } label:{Image(systemName:"trash")}
                    }
                }
            }
            if state.dictionary.isEmpty { Text("Chưa có từ. Thêm thuật ngữ bạn thường dùng hoặc lưu đề xuất sau khi sửa lời.").foregroundStyle(theme.muted) }
        }
    }
}
@MainActor func exportData(_ data:Data?,name:String) {
    guard let data else { return }
    let panel=NSSavePanel(); panel.nameFieldStringValue=name
    if panel.runModal() == .OK,let url=panel.url { do { try data.write(to:url,options:.atomic) } catch { NSSound.beep() } }
}

@MainActor final class PlaybackController:NSObject,ObservableObject,AVAudioPlayerDelegate {
    @Published var frame=0.0
    @Published var playing=false
    @Published var source="system"
    private var player:AVAudioPlayer?
    private var chunks:[AudioChunk]=[]
    private var directory:URL?
    private var current:AudioChunk?
    private var timer:Timer?
    func configure(record:MeetingRecord,directory:URL) { stop(); chunks=record.chunks; self.directory=directory; source=record.sources.contains("system") ? "system":"mic" }
    func refresh(record:MeetingRecord) { chunks=record.chunks }
    func play(at position:Double,source:String? = nil) {
        if let source { self.source=source }
        guard let directory,let chunk=chunks.first(where:{$0.source == self.source && $0.startFrame <= Int(position) && $0.startFrame+$0.frameCount > Int(position)}) ?? chunks.filter({$0.source == self.source && $0.startFrame >= Int(position)}).min(by:{$0.startFrame<$1.startFrame}) else { stop(); return }
        do {
            player=try AVAudioPlayer(contentsOf:directory.appendingPathComponent(chunk.filename)); current=chunk
            player?.delegate=self; player?.currentTime=max(0,(position-Double(chunk.startFrame))/16000); player?.play(); playing=true
            timer?.invalidate(); timer=Timer.scheduledTimer(withTimeInterval:0.15,repeats:true) { [weak self] _ in Task { @MainActor in if let self,let current=self.current,let player=self.player { self.frame=Double(current.startFrame)+player.currentTime*16000 } } }
        } catch { stop() }
    }
    func toggle() { if playing { player?.pause(); playing=false } else { play(at:frame) } }
    func stop() { player?.stop(); playing=false; timer?.invalidate() }
    nonisolated func audioPlayerDidFinishPlaying(_ player:AVAudioPlayer,successfully flag:Bool) { Task { @MainActor in if let current=self.current { self.play(at:Double(current.startFrame+current.frameCount)) } } }
}
struct MeetingPlaybackBar:View {
    @ObservedObject var playback:PlaybackController
    let sources:[String]
    let durationFrames:Int
    var body:some View {
        Card(compact:true) {
            HStack {
                Button { playback.toggle() } label:{Image(systemName:playback.playing ? "pause.fill":"play.fill")}
                Picker("Nguồn",selection:$playback.source) { ForEach(sources,id:\.self) { Text($0 == "mic" ? "Microphone":"Cuộc gọi").tag($0) } }.frame(width:140)
                Slider(value:$playback.frame,in:0...Double(max(1,durationFrames)),onEditingChanged:{editing in if !editing { playback.play(at:playback.frame) }})
                Text("\(Int(playback.frame)/16000)s").monospacedDigit().frame(width:65)
            }
        }
    }
}
struct HistoryView:View {
    @Environment(\.loiTheme) private var theme
    @EnvironmentObject var state:AppState
    @ViewState private var deleteID:String?
    var body:some View {
        LazyVStack(alignment:.leading,spacing:10) {
            PageTitle(title:"Lịch sử",subtitle:"Audio, transcript và ghi chú nằm trên Mac của bạn.",bottomSpacing:8)
            if state.loadingMeetings { ProgressView("Đang mở bản ghi…").controlSize(.small) }
            ForEach(state.meetings) { record in
                Card(compact:true) {
                    HStack {
                        VStack(alignment:.leading,spacing:4) { Text(record.title).font(.headline); Text("\(record.date.formatted()) · \(record.chunks.count) đoạn · \(Double(record.chunks.reduce(0){$0+$1.frameCount*2+44})/1_000_000,specifier:"%.1f") MB · \(record.state)").font(.caption).foregroundStyle(theme.muted) }
                        Spacer(); Button("Mở") { state.selectedMeetingID=record.id; state.section="meetings" }
                        Button(role:.destructive) { deleteID=record.id } label:{Image(systemName:"trash")}.disabled(record.id == state.activeMeetingID)
                    }
                }
            }
            Text("Nhập giọng nói").font(.headline).padding(.top,6)
            ForEach(state.history) { item in
                Card(compact:true) {
                    VStack(alignment:.leading,spacing:6) {
                        HStack(spacing:10) {
                            Text(item.application).font(.caption.weight(.medium))
                            Spacer()
                            Text(item.date.formatted(date:.numeric,time:.shortened)).font(.caption2).foregroundStyle(theme.muted)
                            Button("Sao chép") { state.copy(item.edited) }.buttonStyle(.borderless).controlSize(.small)
                        }
                        Text(item.edited).textSelection(.enabled)
                        DisclosureGroup {
                            Text(item.original).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(.top,4)
                        } label:{
                            Text("Bản gốc · \(item.seconds,specifier:"%.1f")s audio · \(item.latency,specifier:"%.1f")s xử lý").font(.caption).foregroundStyle(theme.muted)
                        }
                    }
                }
            }
        }.alert("Xóa audio, transcript và ghi chú cuộc họp?",isPresented:Binding(get:{deleteID != nil},set:{if !$0 { deleteID=nil }})) {
            Button("Hủy",role:.cancel) { deleteID=nil }
            Button("Xóa",role:.destructive) { if let id=deleteID { state.deleteMeeting(id) }; deleteID=nil }
        }
    }
}
struct SettingsView:View {
    @Environment(\.loiTheme) private var theme
    @EnvironmentObject var state:AppState
    @ViewState private var loginStatus=LoginItem.status
    var body:some View {
        VStack(alignment:.leading,spacing:20) {
            PageTitle(title:"Cài đặt",subtitle:"Kết nối máy chủ, chọn nguồn âm thanh và cách gọi Lời.")
            Card { themeSettings }
            Card { connectionSettings }
            Card { audioSettings }
            Card {
                VStack(alignment:.leading,spacing:10) {
                    Label("Giới hạn ghi âm cuộc họp",systemImage:"timer").font(.headline)
                    Picker("Thời gian ghi",selection:Binding(get:{state.config.effectiveMeetingLimit},set:{
                        state.config.meetingLimitMinutes=$0
                        state.saveConfiguration()
                    })) {
                        ForEach(Configuration.meetingLimits,id:\.self) { minutes in
                            Text("\(minutes) phút").tag(minutes)
                        }
                    }.controlSize(.large).disabled(state.activeMeetingID != nil || state.meetingStarting)
                    Text("Không tính thời gian tạm dừng. Khi đến hạn, Lời tạm dừng và hỏi bạn có muốn ghi thêm 30 phút. Sau 60 giây không phản hồi, Lời tự kết thúc và lưu.").font(.caption).foregroundStyle(theme.muted)
                }
            }
            Card { shortcutSettings }
            Card {
                VStack(alignment:.leading,spacing:12) {
                    Text("Khởi động và quyền").font(.headline)
                    Label("Tự chuẩn bị và giữ model sẵn sàng khi Lời đang chạy",systemImage:"bolt.fill")
                    Text(state.gatewayState.title).font(.caption).foregroundStyle(theme.muted)
                    Toggle("Ẩn khỏi Dock khi chạy nền",isOn:Binding(get:{state.config.menuBarOnly},set:{state.config.menuBarOnly=$0; state.saveConfiguration()}))
                    Text("Nhập giọng nói nhanh chỉ hiện ở menu bar. Khi mở cửa sổ hoặc đang họp, Lời hiện trong Dock để dễ quay lại.").font(.caption).foregroundStyle(theme.muted)
                    Toggle("Tự chèn văn bản khi target còn đúng",isOn:$state.config.insertAutomatically)
                    HStack { Text("Tự mở khi đăng nhập macOS: \(loginStatus)"); Spacer(); Button("Bật") { setLogin(true) }; Button("Tắt") { setLogin(false) } }
                    HStack {
                        Button("Cấp quyền chèn chữ (Accessibility)") { InsertionService.requestPermission() }
                        Button("Quyền microphone") { Task { _ = await AudioCapture.microphonePermission() } }
                        Button("Login Items trong System Settings") { SMAppService.openSystemSettingsLoginItems() }
                    }
                    Text("Tự mở sẽ chuẩn bị model; không tự thu âm.").font(.caption).foregroundStyle(theme.muted)
                }
            }
            Button("Lưu cài đặt") { state.saveConfiguration(); loginStatus=LoginItem.status }.buttonStyle(.borderedProminent).controlSize(.large)
        }.onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in loginStatus=LoginItem.status }
    }
    var themeSettings:some View {
        VStack(alignment:.leading,spacing:14) {
            Label("Giao diện",systemImage:"paintpalette").font(.headline)
            Text("Chọn bảng màu cho ứng dụng và thanh nhập nhanh. Lưu tự động.")
                .font(.caption).foregroundStyle(theme.muted)
            LazyVGrid(columns:[GridItem(.adaptive(minimum:140),spacing:12)],spacing:12) {
                ForEach(AppTheme.allCases) { option in
                    let selected=state.config.effectiveTheme == option
                    Button {
                        state.config.themeID=option.rawValue
                        state.saveConfiguration()
                    } label:{
                        VStack(alignment:.leading,spacing:12) {
                            HStack(spacing:5) {
                                RoundedRectangle(cornerRadius:5).fill(option.accent).frame(width:25,height:32)
                                RoundedRectangle(cornerRadius:5).fill(option.sidebar).frame(height:32)
                                Circle().fill(option.accent.opacity(0.35)).frame(width:16,height:16)
                            }
                            HStack {
                                Text(option.title).font(.system(size:12,weight:.medium))
                                Spacer(minLength:2)
                                Image(systemName:selected ? "checkmark.circle.fill":"circle")
                                    .foregroundStyle(selected ? option.accent:theme.muted.opacity(0.4))
                            }
                        }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
                            .background(option.canvas,in:RoundedRectangle(cornerRadius:10))
                            .overlay(RoundedRectangle(cornerRadius:10).stroke(selected ? option.accent:option.accent.opacity(0.18),lineWidth:selected ? 2:1))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel(option.title)
                        .accessibilityValue(selected ? "Đang chọn":"Chưa chọn")
                }
            }
            Button("Xem thử thanh nhập nhanh",systemImage:"waveform") { state.showHUD?() }
        }
    }
    var connectionSettings:some View {
        VStack(alignment:.leading,spacing:20) {
            Label("AI trên máy chủ",systemImage:"server.rack").font(.headline)
            InputField("Địa chỉ gateway") {
                TextField("http://127.0.0.1:18910/v1",text:$state.config.gatewayURL).loiInput().accessibilityLabel("Địa chỉ gateway")
            }
            InputField("Khóa kết nối",hint:"Nhập token gateway; khi bật SSH, có thể lấy token từ máy chủ đã cấu hình.") {
                SecureField("Khóa gateway",text:$state.key).loiInput().accessibilityLabel("Khóa kết nối")
            }
            Button("Lưu khóa vào Keychain / cấp quyền") { state.authorizeKeychain() }
            Toggle("Kết nối qua SSH tunnel",isOn:$state.config.manageTunnel)
            if state.config.manageTunnel {
                InputField("SSH host",hint:"Hostname hoặc alias từ ~/.ssh/config; dùng SSH key đã được cấu hình.") {
                    TextField("user@speech-server",text:Binding(get:{state.config.sshHost ?? ""},set:{state.config.sshHost=$0})).loiInput().accessibilityLabel("SSH host")
                }
            }
            InputField("Model nhận dạng") {
                Picker("Model nhận dạng",selection:$state.config.asrModel) { ForEach(state.asrModels,id:\.self) { Text($0).tag($0) } }.labelsHidden().controlSize(.large)
            }
            InputField("Model biên tập / tổng hợp") {
                Picker("Model biên tập / tổng hợp",selection:$state.config.textModel) { ForEach(state.textModels,id:\.self) { Text($0).tag($0) } }.labelsHidden().controlSize(.large)
            }
            HStack { Button("Lưu và kiểm tra / làm nóng") { state.saveConfiguration(); Task { await state.connect(warmText:true) } }.disabled(state.isConnecting); if state.isConnecting { ProgressView().controlSize(.small) }; Text(state.status).font(.caption).foregroundStyle(theme.muted) }
        }
    }
    var audioSettings:some View {
        VStack(alignment:.leading,spacing:14) {
            Label("Nguồn âm thanh",systemImage:"waveform").font(.headline)
            InputField("Microphone") { microphonePicker(state:state).labelsHidden() }
            Button("Tải lại thiết bị") { state.devices=AudioCapture.devices() }
            Text("iPhone xuất hiện khi macOS nhận nó làm microphone qua Continuity Camera. Loa là nguồn phát; thu tiếng cuộc gọi qua âm thanh hệ thống.").font(.caption).foregroundStyle(theme.muted)
            Toggle("Cuộc họp: thu microphone",isOn:$state.config.meetingMicrophone)
            Toggle("Cuộc họp: thu âm thanh hệ thống",isOn:$state.config.meetingSystemAudio)
            InputField("Thu âm hệ thống từ") {
                Picker("Thu âm hệ thống từ",selection:$state.config.systemApplication) { Text("Toàn bộ ứng dụng").tag(""); ForEach(state.applications) { Text($0.name).tag($0.id) } }.labelsHidden().controlSize(.large)
            }
            Button("Tải danh sách ứng dụng / xin quyền system capture") { state.refreshApplications() }
            Toggle("Khi mất mic, chọn mic mặc định để tiếp tục",isOn:$state.config.microphoneFallback)
        }.disabled(state.activeMeetingID != nil)
    }
    var shortcutSettings:some View {
        VStack(alignment:.leading,spacing:12) {
            Label("Phím tắt",systemImage:"keyboard").font(.headline)
            InputField("Bấm để nói / dừng và chèn") {
                Picker("Bấm để nói / dừng và chèn",selection:Binding(get:{state.config.effectiveDictationTrigger},set:{state.config.dictationTrigger=$0; state.saveConfiguration()})) {
                    ForEach(DictationTrigger.allCases) { Text($0.title).tag($0) }
                }.labelsHidden().controlSize(.large)
            }
            if state.config.effectiveDictationTrigger == .customShortcut {
                HStack { Text("Tổ hợp đã chọn"); Spacer(); ShortcutRecorder(binding:Binding(get:{state.config.shortcuts[2]},set:{state.config.shortcuts[2]=$0; state.saveConfiguration()})).frame(width:240,height:40) }
            } else if state.config.effectiveDictationTrigger == .rightCommandAndMenu {
                Text("Bấm riêng ⌘ phải trên Mac hoặc Menu giữa Fn và Ctrl phải trên G515. Dùng một trong hai phím để dừng và chèn chữ. Khi Lời chạy, phím Menu sẽ dành cho nhập giọng nói.").font(.caption).foregroundStyle(theme.muted)
                if !state.commandShortcutReady { Button("Cấp quyền Accessibility cho ⌘ phải") { InsertionService.requestPermission() } }
            } else if state.config.effectiveDictationTrigger == .contextMenu {
                Text("Bấm phím Menu giữa Fn và Ctrl phải để nói. Bấm lần nữa để chèn chữ. Khi Lời chạy, phím này sẽ thay cho thao tác mở menu ngữ cảnh.").font(.caption).foregroundStyle(theme.muted)
            } else {
                Text("Bấm riêng phím ⌘ đã chọn, không cần giữ. Các tổ hợp ⌘C, ⌘V, ⌘Tab vẫn dùng bình thường.").font(.caption).foregroundStyle(theme.muted)
                if !state.commandShortcutReady {
                    HStack { Text("Cần quyền Accessibility để dùng phím Command ở ứng dụng khác và tự chèn chữ.").font(.caption); Button("Cấp quyền") { InsertionService.requestPermission() } }
                }
            }
            DisclosureGroup("Phím tắt bổ sung") {
                ForEach(0..<2) { i in
                    HStack { Text(["Mở / ẩn thanh nhập nhanh","Giữ để nói"][i]); Spacer(); ShortcutRecorder(binding:Binding(get:{state.config.shortcuts[i]},set:{state.config.shortcuts[i]=$0; state.saveConfiguration()})).frame(width:240,height:40) }
                }.padding(.top,8)
            }
            HStack {
                VStack(alignment:.leading,spacing:4) {
                    Text("Dịch vùng chọn · Việt ↔ Anh")
                    Text("Tự nhận diện ngôn ngữ. Lời thay văn bản nếu sửa được, hoặc hiện bản dịch và sao chép để bạn đọc.").font(.caption).foregroundStyle(theme.muted)
                }
                Spacer()
                ShortcutRecorder(binding:Binding(get:{state.config.effectiveTranslationShortcut},set:{state.config.translationShortcut=$0; state.saveConfiguration()})).frame(width:240,height:40)
                    .accessibilityLabel("Phím tắt dịch vùng chọn")
            }
            if state.config.effectiveDictationTrigger == .rightCommandAndMenu {
                Text("Dịch nhanh vùng chọn bằng ⇧ phải + ⌘ phải trên Mac hoặc ⇧ phải + Menu trên G515. Phím tắt phía trên vẫn dùng được.").font(.caption).foregroundStyle(theme.muted)
            }
            Button("Khôi phục mặc định: Right Command") { state.config.dictationTrigger = .rightCommand; state.config.shortcuts=Shortcut.defaults; state.saveConfiguration() }
            if state.config.effectiveDictationTrigger == .customShortcut { Text("Để dùng một phím trên G515, chọn Menu trong danh sách phía trên.").font(.caption).foregroundStyle(theme.muted) }
        }
        .disabled(state.phase != "idle")
    }
    func setLogin(_ enabled:Bool) { do { try LoginItem.set(enabled); loginStatus=LoginItem.status } catch { state.error=error.localizedDescription } }
}
struct ShortcutRecorder:NSViewRepresentable {
    @Binding var binding:Shortcut
    func makeNSView(context:Context)->RecorderButton { let view=RecorderButton(); view.changed={binding=$0}; return view }
    func updateNSView(_ view:RecorderButton,context:Context) { if !view.recording { view.title=binding.label }; view.changed={binding=$0} }
}
final class RecorderButton:NSButton {
    var recording=false
    var changed:((Shortcut)->Void)?
    override var acceptsFirstResponder:Bool { true }
    init() { super.init(frame:.zero); bezelStyle = .rounded; controlSize = .large; font = .systemFont(ofSize:14); target=self; action=#selector(start) }
    required init?(coder:NSCoder) { fatalError() }
    @objc func start() { recording=true; title="Nhấn tổ hợp phím…"; window?.makeFirstResponder(self) }
    override func keyDown(with event:NSEvent) {
        guard recording else { super.keyDown(with:event); return }
        if event.keyCode == 53 { recording=false; title="Đã hủy"; return }
        let flags=event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard !flags.intersection([.command,.control,.option]).isEmpty else { NSSound.beep(); return }
        var modifiers:UInt32=0,label=""
        if flags.contains(.control) { modifiers |= 0x1000; label+="⌃" }
        if flags.contains(.option) { modifiers |= 0x800; label+="⌥" }
        if flags.contains(.shift) { modifiers |= 0x200; label+="⇧" }
        if flags.contains(.command) { modifiers |= 0x100; label+="⌘" }
        label += event.keyCode == 49 ? "Space":(event.charactersIgnoringModifiers ?? "?").uppercased()
        recording=false; title=label; changed?(Shortcut(key:UInt32(event.keyCode),modifiers:modifiers,label:label))
    }
}
