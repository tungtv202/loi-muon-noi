import Foundation

enum HUDLayout {
    static let width:CGFloat=344
    static let baseHeight:CGFloat=48
    static let transcriptHeight:CGFloat=24
}

/// Owns only panel visibility. Audio, transcript and history survive panel dismissal.
@MainActor final class HUDPresentation {
    typealias Schedule = (TimeInterval, @escaping @MainActor () -> Void) -> (() -> Void)
    private let schedule:Schedule
    private var cancelDeadline:(() -> Void)?
    private var generation=0
    private(set) var isVisible=false
    private(set) var phase="idle"
    var onShow:(() -> Void)?
    var onHide:(() -> Void)?

    init(schedule:Schedule? = nil) {
        self.schedule=schedule ?? { delay, action in
            let task=Task { @MainActor in
                do { try await Task.sleep(nanoseconds:UInt64(delay*1_000_000_000)); try Task.checkCancellation(); action() }
                catch { /* A new utterance or an explicit dismissal owns the panel now. */ }
            }
            return { task.cancel() }
        }
    }
    func show() {
        invalidate()
        isVisible=true; onShow?()
        // Opening an idle HUD is temporary too; recording transitions cancel this deadline.
        if phase == "idle" { hide(after:5) }
    }
    func toggle() { if isVisible { dismiss() } else { show() } }
    func update(phase:String) {
        guard phase != self.phase else { return }
        self.phase=phase
        invalidate()
        guard isVisible,phase == "idle" else { return }
        // Completion already includes editing and delivery. There is no extra display delay.
        dismiss()
    }
    func dismiss() {
        invalidate()
        guard isVisible else { return }
        isVisible=false; onHide?()
    }
    private func invalidate() { generation += 1; cancelDeadline?(); cancelDeadline=nil }
    private func hide(after delay:TimeInterval) {
        let expected=generation
        cancelDeadline=schedule(delay) { [weak self] in
            guard let self,self.generation == expected,self.phase == "idle" else { return }
            self.dismiss()
        }
    }
}
