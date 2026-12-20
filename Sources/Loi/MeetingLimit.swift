import SwiftUI

extension Configuration {
    static let meetingLimits=[15,30,45,60,90,120,180,240]
    var effectiveMeetingLimit:Int {
        guard let minutes=meetingLimitMinutes,Self.meetingLimits.contains(minutes) else { return 90 }
        return minutes
    }
}

struct MeetingLimitPrompt:Identifiable {
    let id=UUID()
    let meetingID:String
    let deadline:Date
}

struct MeetingLimitView:View {
    @EnvironmentObject var state:AppState
    @Environment(\.loiTheme) private var theme
    let prompt:MeetingLimitPrompt

    var body:some View {
        VStack(alignment:.leading,spacing:14) {
            Label("Đã đến giới hạn ghi âm",systemImage:"clock.badge.checkmark")
                .font(.system(size:19,weight:.semibold)).foregroundStyle(theme.accent)
            Text("Lời đã tạm dừng ghi cuộc họp. Bạn muốn ghi thêm 30 phút không?")
                .font(.system(size:14)).fixedSize(horizontal:false,vertical:true)
            TimelineView(.periodic(from:.now,by:1)) { tick in
                let seconds=max(0,Int(ceil(prompt.deadline.timeIntervalSince(tick.date))))
                Text("Tự kết thúc và lưu sau \(seconds) giây").monospacedDigit().foregroundStyle(theme.muted)
            }
            HStack {
                Button("Ghi thêm 30 phút") { Task { await state.resolveLimit(prompt,extend:true) } }
                    .disabled(state.phase != "idle" || state.meetingStarting)
                Spacer()
                Button("Kết thúc và lưu") { Task { await state.resolveLimit(prompt,extend:false) } }
                    .buttonStyle(.borderedProminent).tint(theme.accent)
            }.controlSize(.large)
        }.padding(22).frame(width:424,height:206)
            .background(.regularMaterial,in:RoundedRectangle(cornerRadius:18))
    }
}
