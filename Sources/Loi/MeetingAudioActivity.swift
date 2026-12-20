import Foundation
import SwiftUI
import AppKit

/// Source indicators observe audio levels without redrawing the transcript workspace.
@MainActor final class MeetingAudioActivity:ObservableObject {
    struct Sample { var level:Double; var receivedAt:Double }
    enum Status:Equatable { case waiting,silent,receiving }
    @Published private(set) var samples:[String:Sample]=[:]
    func receive(source:String,level:Double,at time:Double = ProcessInfo.processInfo.systemUptime) {
        samples[source]=Sample(level:level.isFinite ? min(1,max(0,level)):0,receivedAt:time)
    }
    func status(source:String,at time:Double)->Status {
        guard let sample=samples[source],time-sample.receivedAt<2 else { return .waiting }
        return sample.level>0.025 ? .receiving:.silent
    }
    func reset() { samples=[:] }
}

struct MeetingInputIndicator:View {
    @Environment(\.loiTheme) private var theme
    @ObservedObject var activity:MeetingAudioActivity
    let source:String
    var paused:Bool
    var excluded:Bool
    var body:some View {
        TimelineView(.periodic(from:.now,by:1)) { _ in
            let status=activity.status(source:source,at:ProcessInfo.processInfo.systemUptime)
            HStack(spacing:7) {
                Image(systemName:source == "mic" ? "mic":"speaker.wave.2").foregroundStyle(theme.accent)
                if paused || excluded {
                    Image(systemName:"pause.circle").foregroundStyle(theme.muted)
                } else if status == .waiting {
                    ProgressView().controlSize(.mini).frame(width:20,height:16)
                } else {
                    VoiceWave(level:activity.samples[source]?.level ?? 0,listening:true,color:NSColor(theme.accent)).frame(width:40,height:20)
                }
                Text(label(status)).font(.system(size:11)).foregroundStyle(theme.muted).lineLimit(1)
            }.padding(.horizontal,10).padding(.vertical,6).background(theme.accent.opacity(0.06),in:Capsule())
        }.fixedSize(horizontal:true,vertical:false)
    }
    private func label(_ status:MeetingAudioActivity.Status)->String {
        let name=source == "mic" ? "Mic":"Cuộc gọi"
        if paused { return name+" · Tạm dừng" }
        if excluded { return "Mic · Đang tách lời nhập" }
        switch status {
        case .waiting:return name+" · Chờ tín hiệu"
        case .silent:return name+" · Đang thu, yên lặng"
        case .receiving:return name+" · Có âm thanh"
        }
    }
}
