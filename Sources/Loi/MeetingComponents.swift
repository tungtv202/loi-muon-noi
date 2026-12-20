import SwiftUI

struct MeetingTranscriptRow:View {
    @Environment(\.loiTheme) private var theme
    let segment:TranscriptSegment
    let translation:String?
    var translating=false
    var play:()->Void
    var edit:((String?,Bool)->Void)?
    @ViewState private var editing=false
    @ViewState private var draft=""
    var body:some View {
        VStack(alignment:.leading,spacing:6) {
            HStack(alignment:.firstTextBaseline,spacing:12) {
                Text(segment.isUncertain ? (segment.unverifiedText ?? "Cần kiểm tra"):segment.text).font(.system(size:14)).foregroundStyle(theme.muted)
                    .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                Button(action:play) {
                    Label("\(segment.source == "mic" ? "Mic":"Âm thanh ứng dụng") · \(Int(segment.time)/60):\(String(format:"%02d",Int(segment.time)%60))",systemImage:"play.circle")
                        .font(.system(size:11)).foregroundStyle(theme.accent)
                }.buttonStyle(.plain).fixedSize().help("Nghe lại đoạn này")
            }
            if let edit {
                HStack {
                    Button("Sửa / xác nhận") { draft=segment.text.isEmpty ? (segment.unverifiedText ?? ""):segment.text; editing=true }
                    if segment.beforeManualEdit != nil { Button("Hoàn tác") { edit(nil,true) } }
                }.buttonStyle(.plain).font(.caption)
                .popover(isPresented:$editing) {
                    VStack(alignment:.leading,spacing:12) {
                        Text("Đối chiếu lời nói").font(.headline)
                        TextEditor(text:$draft).frame(width:360,height:120)
                        HStack {
                            Button("Không có lời") { edit("",false); editing=false }
                            Spacer()
                            Button("Lưu") { edit(draft,false); editing=false }
                        }
                    }.padding(16)
                }
            }
            if segment.isUncertain {
                Label("Chưa dùng cho bản dịch và Ý chính",systemImage:"exclamationmark.circle").font(.caption).foregroundStyle(.orange)
                if let candidate=segment.unverifiedText,!candidate.isEmpty {
                    DisclosureGroup("Chi tiết bản nhận dạng") { Text(candidate).font(.caption).textSelection(.enabled) }
                        .font(.caption).foregroundStyle(theme.muted)
                }
            } else { HStack(spacing:6) {
                if translation == nil && translating { ProgressView().controlSize(.mini) }
                Text(translation ?? (translating ? "Đang dịch sang tiếng Việt…":"Chờ bản dịch tiếng Việt…"))
                    .font(.system(size:14,weight:translation == nil ? .regular:.medium))
                    .foregroundStyle(translation == nil ? theme.muted:Color.primary)
                    .textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
            } }
        }.fixedSize(horizontal:false,vertical:true).accessibilityElement(children:.contain)
    }
}

struct MeetingNotesTimeline:View {
    @Environment(\.loiTheme) private var theme
    let blocks:[MeetingNoteBlock]
    let segments:[TranscriptSegment]
    var play:(TranscriptSegment)->Void
    var body:some View {
        LazyVStack(alignment:.leading,spacing:20) {
            ForEach(blocks) { block in
                VStack(alignment:.leading,spacing:10) {
                    HStack(spacing:7) {
                        Circle().fill(theme.accent).frame(width:6,height:6)
                        Text("\(clock(block.startFrame)) – \(clock(block.endFrame))")
                            .font(.system(size:11,weight:.medium)).monospacedDigit().foregroundStyle(theme.muted)
                        Rectangle().fill(theme.muted.opacity(0.16)).frame(height:1)
                    }
                    if block.notes.points.isEmpty {
                        if !block.notes.overview.isEmpty { Text(block.notes.overview).font(.system(size:14)).textSelection(.enabled) }
                    } else {
                        items(block.notes.points,title:nil,keys:block.segmentKeys)
                    }
                    items(block.notes.decisions,title:"Quyết định",keys:block.segmentKeys)
                    items(block.notes.actions,title:"Việc cần làm",keys:block.segmentKeys)
                    items(block.notes.questions,title:"Câu hỏi còn mở",keys:block.segmentKeys)
                    if let source=segments.filter({ s in s.usableForNotes && block.notes.citedIDs.contains(s.id) && block.segmentKeys.contains("\(s.id):\(s.revision)") }).min(by:{$0.startFrame<$1.startFrame}) {
                        Button { play(source) } label:{Label("Nghe đoạn gốc",systemImage:"play.circle")}
                            .buttonStyle(.plain).font(.system(size:11)).foregroundStyle(theme.accent)
                    }
                }.frame(maxWidth:.infinity,alignment:.leading)
            }
        }.transaction { $0.animation=nil }
    }
    @ViewBuilder private func items(_ values:[EvidenceItem],title:String?,keys:[String])->some View {
        if !values.isEmpty {
            if let title { Text(title).font(.system(size:11,weight:.semibold)).foregroundStyle(theme.accent) }
            ForEach(values) { item in
                HStack(alignment:.top,spacing:7) {
                    Text("•").foregroundStyle(theme.accent)
                    VStack(alignment:.leading,spacing:3) {
                        HStack(alignment:.top) {
                            Text(item.text).font(.system(size:14)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading)
                            if let source=segments.filter({$0.usableForNotes && item.segmentIDs.contains($0.id) && keys.contains("\($0.id):\($0.revision)")}).min(by:{$0.startFrame<$1.startFrame}) {
                                Button { play(source) } label:{Image(systemName:"play.circle")}
                                    .buttonStyle(.plain).help("Nghe nguồn của ý này")
                            }
                        }
                        if let owner=item.owner { Text(owner).font(.caption).foregroundStyle(theme.muted) }
                        if let due=item.due { Text(due).font(.caption).foregroundStyle(theme.muted) }
                    }.frame(maxWidth:.infinity,alignment:.leading)
                }
            }
        }
    }
    private func clock(_ frame:Int)->String { "\(frame/16000/60):\(String(format:"%02d",frame/16000%60))" }
}
