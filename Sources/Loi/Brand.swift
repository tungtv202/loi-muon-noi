import AppKit

enum LoiBrand {
    static let appIcon:NSImage? = {
        Bundle.main.url(forResource:"LoiLogo",withExtension:"png").flatMap { NSImage(contentsOf:$0) }
    }()

    /// Use the approved full-color artwork across Dock, sidebar and menu bar.
    /// It is deliberately not a template, so macOS preserves the orange/red gradient.
    static func menuIcon()->NSImage {
        let image=NSImage(size:NSSize(width:20,height:20),flipped:false) { rect in
            if let appIcon {
                NSGraphicsContext.current?.imageInterpolation = .high
                appIcon.draw(in:rect,from:.zero,operation:.sourceOver,fraction:1)
            } else {
                NSColor(srgbRed:0.95,green:0.28,blue:0.06,alpha:1).setFill()
                NSBezierPath(roundedRect:rect.insetBy(dx:1,dy:1),xRadius:5,yRadius:5).fill()
                NSImage(systemSymbolName:"waveform",accessibilityDescription:nil)?.draw(in:rect.insetBy(dx:4,dy:4))
            }
            return true
        }
        image.isTemplate=false
        image.accessibilityDescription="Lời"
        return image
    }
}
