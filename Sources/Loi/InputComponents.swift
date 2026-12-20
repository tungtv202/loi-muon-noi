import SwiftUI

/// Shared spacing and focus treatment; the native field keeps selection, IME and keyboard behavior.
private struct InputSurface:ViewModifier {
    @Environment(\.loiTheme) private var theme
    @Environment(\.isEnabled) private var enabled
    @FocusState private var focused:Bool
    var multiline=false
    func body(content:Content)->some View {
        content.textFieldStyle(.plain).font(.system(size:14))
            .focused($focused)
            .padding(.horizontal,12).padding(.vertical,multiline ? 12:10)
            .frame(maxWidth:.infinity,minHeight:44,alignment:.leading)
            .background(theme.canvas.opacity(enabled ? 0.75:0.4),in:RoundedRectangle(cornerRadius:10))
            .overlay(RoundedRectangle(cornerRadius:10).stroke(focused ? theme.accent:theme.muted.opacity(0.23),lineWidth:focused ? 1.5:1))
    }
}
extension View {
    func loiInput()->some View { modifier(InputSurface()) }
}

struct InputField<Content:View>:View {
    @Environment(\.loiTheme) private var theme
    let title:String
    let hint:String?
    let content:Content
    init(_ title:String,hint:String? = nil,@ViewBuilder content:()->Content) {
        self.title=title; self.hint=hint; self.content=content()
    }
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            Text(title).font(.system(size:13,weight:.medium)).foregroundStyle(theme.muted)
            content.frame(maxWidth:.infinity,alignment:.leading)
            if let hint { Text(hint).font(.system(size:12)).foregroundStyle(theme.muted).fixedSize(horizontal:false,vertical:true) }
        }.frame(maxWidth:.infinity,alignment:.leading)
    }
}

struct LoiTextEditor:View {
    @Binding var text:String
    let label:String
    var height:CGFloat=150
    var body:some View {
        TextEditor(text:$text).scrollContentBackground(.hidden)
            .font(.system(size:15)).lineSpacing(4).frame(height:height)
            .modifier(InputSurface(multiline:true)).accessibilityLabel(label)
    }
}
