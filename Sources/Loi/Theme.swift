import SwiftUI
import AppKit

enum AppTheme:String,CaseIterable,Identifiable {
    case forest,ocean,lavender,rose,sunset
    var id:String { rawValue }
    var title:String {
        switch self {
        case .forest:return "Rừng xanh"
        case .ocean:return "Đại dương"
        case .lavender:return "Tím lavender"
        case .rose:return "Hoa hồng"
        case .sunset:return "Cam hoàng hôn"
        }
    }
    private var colors:[UInt32] {
        // Accent, canvas, sidebar, muted text, waveform. The capsule keeps a neutral dark surface.
        switch self {
        case .forest:return [0x30664F,0xF7FAF5,0xEDF2EB,0x647869,0xB5CFA6]
        case .ocean:return [0x176B9B,0xF3F9FD,0xE6F1F8,0x5D7383,0x8DDAF3]
        case .lavender:return [0x7954AA,0xFAF7FE,0xF0E9F8,0x7A688E,0xD7B9FA]
        case .rose:return [0xAB456F,0xFFF7FA,0xF9EAF0,0x8B6374,0xF6B6D2]
        case .sunset:return [0xA75A20,0xFFFAF3,0xFAEDDC,0x836E57,0xFFD09A]
        }
    }
    private func color(_ index:Int)->Color { Color(nsColor:native(index)) }
    private func native(_ index:Int)->NSColor {
        let hex=colors[index]
        return NSColor(srgbRed:CGFloat((hex>>16)&255)/255,green:CGFloat((hex>>8)&255)/255,blue:CGFloat(hex&255)/255,alpha:1)
    }
    var accent:Color { color(0) }
    var canvas:Color { color(1) }
    var sidebar:Color { color(2) }
    var muted:Color { color(3) }
    var hud:Color { Color(red:32.0/255,green:42.0/255,blue:39.0/255) }
    var wave:NSColor { native(4) }
}

private struct LoiThemeKey:EnvironmentKey { static let defaultValue=AppTheme.forest }
extension EnvironmentValues {
    var loiTheme:AppTheme {
        get { self[LoiThemeKey.self] }
        set { self[LoiThemeKey.self]=newValue }
    }
}

struct ThemedRoot<Content:View>:View {
    let state:AppState
    @ViewState private var theme:AppTheme
    @ViewBuilder let content:()->Content
    @MainActor init(state:AppState,@ViewBuilder content:@escaping ()->Content) {
        self.state=state; self.content=content
        _theme=ViewState(initialValue:state.config.effectiveTheme)
    }
    var body:some View {
        content().environmentObject(state).environment(\.loiTheme,theme).tint(theme.accent)
            .onReceive(state.$config.map(\.effectiveTheme).removeDuplicates()) { theme=$0 }
    }
}
