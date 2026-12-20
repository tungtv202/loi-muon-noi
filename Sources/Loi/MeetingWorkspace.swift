import SwiftUI

struct MeetingPane<Header:View,Content:View>:View {
    @Environment(\.loiTheme) private var theme
    let header:Header
    let content:Content
    init(@ViewBuilder header:()->Header,@ViewBuilder content:()->Content) { self.header=header(); self.content=content() }
    var body:some View {
        VStack(spacing:0) {
            header.padding(.horizontal,16).padding(.vertical,12)
            Divider()
            content.frame(maxWidth:.infinity,maxHeight:.infinity)
        }.background(.white,in:RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).stroke(theme.accent.opacity(0.12)))
            .clipShape(RoundedRectangle(cornerRadius:12))
    }
}

struct MeetingView:View {
    @Environment(\.loiTheme) private var theme
    @EnvironmentObject var state:AppState
    @ViewState private var playback=PlaybackController()
    @ViewState private var selectedRun=""
    @ViewState private var showDetails=false
    @ViewState private var showNotes=false
    @ViewState private var follow=true
    @ViewState private var followNotes=true
    @ViewState private var notesUserScrolling=false
    @ViewState private var exporting=false
    @ViewState private var exportSuggestion:(key:String,title:String)?
    var record:MeetingRecord? { state.meetings.first{$0.id == state.selectedMeetingID} ?? state.meeting ?? state.meetings.first }
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            toolbar
            if state.activeMeetingID == nil {
                HStack(alignment:.top,spacing:12) {
                    Picker("Ngôn ngữ",selection:Binding(get:{state.config.effectiveMeetingLanguage},set:{state.config.meetingLanguage=$0;state.saveConfiguration()})) {
                        Text("English").tag("en"); Text("Auto").tag("auto")
                    }.frame(width:180)
                    InputField("Thuật ngữ gợi ý") {
                        TextField("Project Atlas, TypeScript…",text:Binding(get:{state.config.effectiveMeetingVocabulary},set:{state.config.meetingVocabulary=$0;state.saveConfiguration()})).loiInput()
                    }
                    Button("Mặc định") { state.config.meetingVocabulary=Configuration.meetingVocabularyDefault; state.saveConfiguration() }
                }
            }
            if let warning=state.pressureWarning {
                Label("máy chủ · "+warning+" · Kết quả có thể chậm",systemImage:"exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(theme.accent)
            }
            if state.loadingMeetings { ProgressView("Đang mở bản ghi…").controlSize(.small); Spacer() }
            else if let record { workspace(record) }
            else {
                Spacer()
                VStack(spacing:10) {
                    Image(systemName:"person.2.wave.2").font(.system(size:30)).foregroundStyle(theme.accent)
                    Text(state.meetingStarting ? "Đang chuẩn bị âm thanh…":"Sẵn sàng cho cuộc họp").font(.headline)
                    if state.meetingStarting { ProgressView().controlSize(.small) }
                    Text("Lời gốc, bản dịch và các ý đã chốt sẽ xuất hiện ở đây.").foregroundStyle(theme.muted)
                }.frame(maxWidth:.infinity)
                Spacer()
            }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
            .onAppear { setupPlayback() }.onDisappear { playback.stop() }
            .onChange(of:record?.chunks.count) { _ in if let record { playback.refresh(record:record) } }
            .onChange(of:record?.id) { _ in selectedRun=""; setupPlayback() }
    }
    private var toolbar:some View {
        HStack(spacing:10) {
            Text(record?.title.isEmpty == false ? record!.title:"Cuộc họp")
                .font(.system(size:21,weight:.semibold)).lineLimit(1).frame(maxWidth:.infinity,alignment:.leading)
            if let record {
                Text(clock(record.durationFrames)).monospacedDigit().font(.system(size:13,weight:.medium)).foregroundStyle(theme.muted)
                Button { showNotes.toggle() } label:{Label("Ghi chú",systemImage:"square.and.pencil")}
                    .popover(isPresented:$showNotes) { personalNotes(record) }
                Button { showDetails.toggle() } label:{Image(systemName:"ellipsis")}
                    .help("Tên, bản nhận dạng và xuất biên bản").accessibilityLabel("Chi tiết cuộc họp")
                    .popover(isPresented:$showDetails) { details(record) }
            }
            if state.activeMeetingID != nil {
                if record?.id != state.activeMeetingID {
                    Button("Về cuộc họp đang ghi") { state.selectedMeetingID=state.activeMeetingID }
                }
                Button(state.meetingPaused ? "Tiếp tục":"Tạm dừng") { Task { if state.meetingPaused { await state.resumeMeeting() } else { await state.pauseMeeting() } } }
                    .disabled(state.limitPrompt != nil || state.meetingStarting)
                Button("Kết thúc") { Task { await state.stopMeeting() } }.buttonStyle(.borderedProminent)
            } else {
                Button(state.meetingStarting ? "Đang chuẩn bị…":"Bắt đầu cuộc họp") { Task { await state.startMeeting() } }
                    .buttonStyle(.borderedProminent).disabled(state.meetingStarting || state.loadingMeetings)
            }
        }.controlSize(.regular).frame(minHeight:34)
    }
    @ViewBuilder private func workspace(_ record:MeetingRecord)->some View {
        let run=record.runs.first{$0.id == selectedRun} ?? record.activeRun
        let active=record.id == state.activeMeetingID
        HStack(spacing:10) {
            if active {
                ForEach(record.sources,id:\.self) { source in
                    MeetingInputIndicator(activity:state.meetingAudioActivity,source:source,paused:state.meetingPaused,excluded:source == "mic" && state.micExcluded)
                }
            } else {
                Label("Bản ghi đã lưu",systemImage:"checkmark.circle").font(.caption).foregroundStyle(theme.muted)
            }
            Spacer(minLength:4)
            if state.micUnavailable && active { Label("Mic mất kết nối",systemImage:"mic.slash").font(.caption).foregroundStyle(.orange) }
            if let run,!state.translatingSegmentIDs.isDisjoint(with:Set(run.segments.map(\.id))) {
                ProgressView().controlSize(.mini); Text("Đang dịch…").font(.caption).foregroundStyle(theme.muted)
            }
        }.frame(minHeight:28)
        HStack(spacing:12) {
            transcript(record,run:run,active:active)
            insights(record,run:run).frame(width:320)
        }.frame(maxWidth:.infinity,maxHeight:.infinity)
        MeetingPlaybackBar(playback:playback,sources:record.sources,durationFrames:record.durationFrames)
    }
    private func transcript(_ record:MeetingRecord,run:TranscriptionRun?,active:Bool)->some View {
        let segments=(run?.segments ?? []).filter{!$0.text.isEmpty || $0.isUncertain}.sorted{$0.startFrame<$1.startFrame}
        let last=segments.last.map { "\($0.id):\($0.revision)" } ?? ""
        return ScrollViewReader { proxy in
            MeetingPane {
                HStack(spacing:8) {
                    Text("Cuộc trò chuyện").font(.headline)
                    Spacer()
                    if active && record.chunks.count>(run?.completedChunks.count ?? 0) { ProgressView().controlSize(.mini) }
                    Text("\(run?.completedChunks.count ?? 0)/\(record.chunks.count) đã chốt").font(.caption).foregroundStyle(theme.muted)
                    if active {
                        Button {
                            follow.toggle()
                            if follow { proxy.scrollTo("meeting-end",anchor:.bottom) }
                        } label:{Image(systemName:follow ? "arrow.down.to.line.circle.fill":"arrow.down.to.line.circle")}
                            .buttonStyle(.plain).foregroundStyle(theme.accent).help("Bật/tắt cuộn theo lời mới")
                            .accessibilityLabel(follow ? "Tắt cuộn theo lời mới":"Bật cuộn theo lời mới")
                    }
                }
            } content:{
                ScrollView {
                    LazyVStack(alignment:.leading,spacing:12) {
                        ForEach(segments) { segment in
                            MeetingTranscriptRow(segment:segment,translation:run?.translation(for:segment),translating:state.translatingSegmentIDs.contains(segment.id)) {
                                playback.play(at:Double(segment.startFrame),source:segment.source)
                            } edit: { text,undo in
                                if let run { state.editMeetingSegment(record.id,runID:run.id,original:segment,text:text,undo:undo) }
                            }
                            Divider()
                        }
                        if active {
                            ForEach(state.meetingLive.keys.sorted(),id:\.self) { source in
                                if let text=state.meetingLive[source],!text.isEmpty {
                                    HStack(alignment:.top,spacing:8) {
                                        ProgressView().controlSize(.mini)
                                        Text(text).font(.system(size:14)).italic().foregroundStyle(theme.muted).textSelection(.enabled)
                                    }
                                }
                            }
                        }
                        if segments.isEmpty {
                            Text(active ? "Đang chờ lời nói. Theo dõi tín hiệu mic và cuộc gọi ở phía trên.":"Bản ghi chưa có lời thoại.")
                                .font(.callout).foregroundStyle(theme.muted).padding(.vertical,16)
                        }
                        if !state.translationNotice.isEmpty { Text(state.translationNotice).font(.caption).foregroundStyle(theme.muted) }
                        Color.clear.frame(height:1).id("meeting-end")
                    }.padding(16)
                }.onChange(of:last) { _ in
                    if follow && active { withAnimation(.easeOut(duration:0.18)) { proxy.scrollTo("meeting-end",anchor:.bottom) } }
                }
            }
        }
    }
    private func insights(_ record:MeetingRecord,run:TranscriptionRun?)->some View {
        let active=record.id == state.activeMeetingID
        let signature=(run?.displayedNoteBlocks ?? []).map { $0.id }.joined(separator:",")
        return ScrollViewReader { proxy in
            MeetingPane {
                HStack(spacing:8) {
                    Text("Ý chính").font(.headline); Spacer()
                    if state.summaryRunID == run?.id { ProgressView().controlSize(.mini) }
                    if active {
                        Button {
                            followNotes.toggle()
                            if followNotes { proxy.scrollTo("notes-end",anchor:.bottom) }
                        } label:{Image(systemName:followNotes ? "arrow.down.to.line.circle.fill":"arrow.down.to.line.circle")}
                            .buttonStyle(.plain).help("Theo dõi ý mới")
                    }
                }
            } content:{
                ScrollView {
                    VStack(alignment:.leading,spacing:14) {
                        if let run,!run.displayedNoteBlocks.isEmpty {
                            MeetingNotesTimeline(blocks:run.displayedNoteBlocks,segments:run.segments) { segment in playback.play(at:Double(segment.startFrame),source:segment.source) }
                        } else {
                            Text("Các ý đã chốt sẽ nối thêm ở đây theo từng đoạn.").font(.callout).foregroundStyle(theme.muted)
                        }
                        Color.clear.frame(height:1).id("notes-end").background(GeometryReader { geometry in
                            Color.clear.preference(key:MeetingNotesEnd.self,value:geometry.frame(in:.named("notes-scroll")).maxY)
                        })
                    }.padding(16).frame(maxWidth:.infinity,alignment:.leading)
                }.coordinateSpace(name:"notes-scroll")
                    .onScrollPhaseChange { _,phase in notesUserScrolling = phase == .interacting || phase == .decelerating }
                    .background(GeometryReader { viewport in
                        Color.clear.onPreferenceChange(MeetingNotesEnd.self) { bottom in
                            if active && notesUserScrolling { followNotes=bottom <= viewport.size.height+70 }
                        }
                    })
                    .onChange(of:signature) { _ in
                        if followNotes && active { proxy.scrollTo("notes-end",anchor:.bottom) }
                    }
            }
        }
    }
    private func personalNotes(_ record:MeetingRecord)->some View {
        VStack(alignment:.leading,spacing:12) {
            Text("Ghi chú của bạn").font(.headline)
            LoiTextEditor(text:Binding(get:{self.record?.manualNotes ?? record.manualNotes},set:{value in state.update(record.id){$0.manualNotes=value}}),label:"Ghi chú của bạn",height:220)
            Text("Tự lưu trên Mac.").font(.caption).foregroundStyle(theme.muted)
        }.padding(20).frame(width:420)
    }
    private func details(_ record:MeetingRecord)->some View {
        VStack(alignment:.leading,spacing:16) {
            Text("Chi tiết cuộc họp").font(.headline)
            InputField("Tên cuộc họp") {
                TextField("Đặt tên để dễ tìm lại",text:Binding(get:{self.record?.title ?? record.title},set:{value in state.update(record.id){$0.title=value}})).loiInput()
            }
            Picker("Bản nhận dạng",selection:$selectedRun) {
                Text("Bản đang dùng").tag("")
                ForEach(record.runs) { Text("\($0.model) · \($0.date.formatted(date:.omitted,time:.shortened))").tag($0.id) }
            }
            if record.id != state.activeMeetingID {
                Button("Nhận dạng lại: \(state.config.asrModel)") { state.retranscribe(record.id) }
                if record.runs.contains(where:{$0.state == "staging"}) { Button("Hủy lượt mới") { state.cancelRetranscription(record.id) } }
            }
            Button { Task { await exportMeeting(record) } } label:{
                HStack(spacing:7) {
                    if exporting { ProgressView().controlSize(.mini) }
                    Text(exporting ? "Đang gợi ý tên…":"Xuất biên bản")
                }
            }.disabled(exporting)
            if state.micUnavailable { Button("Thử lại microphone") { Task { await state.recoverMicrophone() } } }
            if state.micExcluded && record.id == state.activeMeetingID {
                Text("Mic nhập giọng nói đang được loại khỏi cuộc họp.").font(.caption)
                if state.phase == "idle" { Button("Khôi phục mic cuộc họp") { Task { await state.pauseMeeting(); await state.resumeMeeting() } } }
            }
            Text("Khi nói riêng, mute mic trong Meet/Zoom và nên dùng tai nghe. Lời không tắt mic của ứng dụng gọi.").font(.caption).foregroundStyle(theme.muted)
        }.padding(20).frame(width:420)
    }
    private func setupPlayback() { if let record { playback.configure(record:record,directory:state.store.recordingURL(record.id).appendingPathComponent("audio")) } }
    @MainActor private func exportMeeting(_ record:MeetingRecord) async {
        guard !exporting else { return }
        exporting=true; defer { exporting=false }
        var snapshot=record
        if record.runs.contains(where:{$0.id == selectedRun}) { snapshot.activeRunID=selectedRun }
        let run=snapshot.activeRun
        let sourceKey="\(snapshot.id)|\(snapshot.title)|\(run?.id ?? "")|\(run?.noteBlocks.last?.id ?? "")|\(MeetingExportName.context(snapshot))"
        let title:String
        if let cached=exportSuggestion,cached.key == sourceKey { title=cached.title }
        else {
            var config=state.config
            if let run { config.gatewayURL=run.gatewayURL; config.textModel=run.textModel }
            title=(try? await ModelAPI(config:config,key:state.key).suggestMeetingExportTitle(snapshot)) ?? MeetingExportName.fallbackTitle(snapshot)
            exportSuggestion=(sourceKey,title)
        }
        showDetails=false
        exportData(snapshot.markdown.data(using:.utf8),name:MeetingExportName.filename(snapshot,title:title))
    }
    private func clock(_ frame:Int)->String { "\(frame/16000/60):\(String(format:"%02d",frame/16000%60))" }
}

private struct MeetingNotesEnd:PreferenceKey {
    static let defaultValue:CGFloat = 0
    static func reduce(value:inout CGFloat,nextValue:()->CGFloat) { value=nextValue() }
}
