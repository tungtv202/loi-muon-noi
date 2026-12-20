import XCTest
@testable import Loi

@MainActor private final class HUDClock {
    struct Entry { var deadline:Double; var action:@MainActor () -> Void; var cancelled=false }
    var now=0.0
    var entries:[Entry]=[]
    func schedule(_ delay:TimeInterval,_ action:@escaping @MainActor () -> Void)->()->Void {
        let index=entries.count
        entries.append(Entry(deadline:now+delay,action:action))
        return { self.entries[index].cancelled=true }
    }
    func advance(_ seconds:Double) {
        now += seconds
        for index in entries.indices where !entries[index].cancelled && entries[index].deadline <= now {
            entries[index].cancelled=true; entries[index].action()
        }
    }
}
final class HUDPresentationTests:XCTestCase {
    @MainActor func testCompletedResultHidesWithoutLosingStoredResult() {
        let clock=HUDClock()
        // Manual clock: no animation, microphone, or real-time sleeps.
        let panel=HUDPresentation(schedule:clock.schedule)
        var hides=0
        panel.onHide={hides += 1}
        panel.show(); panel.update(phase:"preparing")
        clock.advance(20); XCTAssertTrue(panel.isVisible)
        panel.update(phase:"listening")
        clock.advance(20); XCTAssertTrue(panel.isVisible)
        panel.update(phase:"finalizing")
        clock.advance(20); XCTAssertTrue(panel.isVisible)
        panel.update(phase:"editing")
        clock.advance(20); XCTAssertTrue(panel.isVisible)
        panel.update(phase:"idle")
        XCTAssertFalse(panel.isVisible); XCTAssertEqual(hides,1)
        // No clock advance is required; repeated refreshes must not dismiss twice.
        panel.update(phase:"idle")
        XCTAssertFalse(panel.isVisible); XCTAssertEqual(hides,1)
    }
    @MainActor func testNewUtteranceInvalidatesOldDeadlineEvenIfItFiresLate() {
        let clock=HUDClock()
        let hud=HUDPresentation(schedule:clock.schedule)
        hud.show()
        let stale=clock.entries.last!.action
        hud.update(phase:"preparing")
        stale(); XCTAssertTrue(hud.isVisible)
        clock.advance(10); XCTAssertTrue(hud.isVisible)
        hud.dismiss(); XCTAssertFalse(hud.isVisible)
    }
    @MainActor func testCompletionHidesIndependentlyOfDictionarySuggestionAndCancelIsImmediate() {
        let clock=HUDClock(),hud=HUDPresentation(schedule:clock.schedule)
        hud.show(); hud.update(phase:"editing")
        hud.update(phase:"idle")
        clock.advance(60); XCTAssertFalse(hud.isVisible)
        hud.update(phase:"idle")
        XCTAssertFalse(hud.isVisible)
        hud.show(); hud.update(phase:"listening")
        hud.dismiss(); XCTAssertFalse(hud.isVisible)
        clock.advance(60); XCTAssertFalse(hud.isVisible)
    }
    @MainActor func testIdleOpenTimesOutAndToggleDismisses() {
        let clock=HUDClock(),hud=HUDPresentation(schedule:clock.schedule)
        hud.toggle(); XCTAssertTrue(hud.isVisible)
        hud.toggle(); XCTAssertFalse(hud.isVisible)
        hud.show(); clock.advance(5.1); XCTAssertFalse(hud.isVisible)
    }
}
