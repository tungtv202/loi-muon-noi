import SwiftUI

struct TranslationPreview:View {
    @Environment(\.loiTheme) private var theme
    let text:String
    let copied:Bool
    let close:()->Void
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Label("Bản dịch",systemImage:"character.bubble").font(.headline).foregroundStyle(theme.accent)
                Spacer()
                if copied { Label("Đã sao chép",systemImage:"checkmark").font(.caption).foregroundStyle(theme.muted) }
                Button(action:close) { Image(systemName:"xmark").frame(width:24,height:24) }
                    .buttonStyle(.plain).accessibilityLabel("Đóng bản dịch")
            }
            ScrollView {
                Text(text).font(.system(size:15)).lineSpacing(4)
                    .frame(maxWidth:.infinity,alignment:.leading).fixedSize(horizontal:false,vertical:true)
            }
        }.padding(18).background(.regularMaterial,in:RoundedRectangle(cornerRadius:16))
    }
}
