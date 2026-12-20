import AppKit
import SwiftUI
import QuartzCore

/// Only the tiny meter view observes audio samples, never the whole application state.
@MainActor final class AudioMeter:ObservableObject {
    @Published private(set) var level:Double=0
    func update(_ sample:Double) {
        let value=sample.isFinite ? min(1,max(0,sample)):0
        if abs(level-value)>0.002 || (value == 0 && level != 0) { level=value }
    }
}

struct LiveVoiceMeter:View {
    @ObservedObject var meter:AudioMeter
    var listening:Bool
    var color:NSColor
    var body:some View { VoiceWave(level:meter.level,listening:listening,color:color) }
}

/// Core Animation interpolates between meter samples without redrawing the whole HUD per frame.
struct VoiceWave:NSViewRepresentable {
    var level:Double
    var listening:Bool
    var color:NSColor
    func makeNSView(context:Context)->VoiceWaveView { VoiceWaveView() }
    func updateNSView(_ view:VoiceWaveView,context:Context) {
        view.setColor(color)
        view.update(level:listening ? level:0)
    }
}

final class VoiceWaveView:NSView {
    private var bars:[CALayer]=[]
    private var lastLevel = -1.0
    override init(frame:NSRect) {
        super.init(frame:frame)
        wantsLayer=true
        for _ in 0..<9 {
            let bar=CALayer()
            bar.backgroundColor=NSColor(srgbRed:0.71,green:0.81,blue:0.65,alpha:1).cgColor
            bar.cornerRadius=1.5
            layer?.addSublayer(bar); bars.append(bar)
        }
        setAccessibilityElement(true)
        setAccessibilityLabel("Mức âm thanh")
        setAccessibilityRole(.levelIndicator)
    }
    required init?(coder:NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var intrinsicContentSize:NSSize { NSSize(width:40,height:24) }
    func setColor(_ color:NSColor) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for bar in bars { bar.backgroundColor=color.cgColor }
        CATransaction.commit()
    }
    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i,bar) in bars.enumerated() {
            bar.position=CGPoint(x:bounds.midX+CGFloat(i-4)*4,y:bounds.midY)
            if bar.bounds.isEmpty { bar.bounds=CGRect(x:0,y:0,width:2.5,height:3) }
        }
        CATransaction.commit()
    }
    func update(level:Double) {
        let value=level.isFinite ? min(1,max(0,level)):0
        guard abs(value-lastLevel)>0.002 else { return }
        let rising=value>lastLevel
        lastLevel=value
        let profile:[Double]=[0.28,0.48,0.70,0.9,1,0.88,0.66,0.45,0.26]
        let time=CACurrentMediaTime()
        let reduced=NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for (i,bar) in bars.enumerated() {
            let ripple=0.88+0.12*sin(time*6+Double(i)*0.8)
            let height=3+17*sqrt(value)*profile[i]*ripple
            let next=CGRect(x:0,y:0,width:2.5,height:height)
            let previous=bar.presentation()?.bounds ?? bar.bounds
            bar.bounds=next
            if !reduced,window != nil {
                let motion=CABasicAnimation(keyPath:"bounds")
                motion.fromValue=NSValue(rect:previous); motion.toValue=NSValue(rect:next)
                motion.duration=rising ? 0.12:0.22
                motion.timingFunction=CAMediaTimingFunction(name:.easeOut)
                bar.add(motion,forKey:"meter")
            } else { bar.removeAllAnimations() }
        }
        CATransaction.commit()
    }
}
