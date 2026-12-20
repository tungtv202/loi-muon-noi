import Foundation

/// In dual-key mode wait for release so Menu or Command can be pressed before Shift.
/// Any other typing (including Cmd-Shift-T) cancels the gesture.
struct ShiftTranslationGesture {
    enum Key { case command, menu }
    enum Action { case dictate, translate }
    private var held:Key?
    private var shifted=false
    private var began=0.0

    mutating func cancel() { held=nil; shifted=false }
    mutating func rightShiftDown() {
        if held != nil { shifted=true }
    }
    mutating func press(_ key:Key, shifted:Bool, time:Double) {
        if held == key { return }
        guard held == nil else { cancel(); return }
        held=key
        self.shifted=shifted
        began=time
    }
    mutating func release(_ key:Key,time:Double)->Action? {
        defer { cancel() }
        guard held == key,time>=began,time-began<=0.8 else { return nil }
        return shifted ? .translate : .dictate
    }
}
