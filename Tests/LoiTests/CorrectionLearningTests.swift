import XCTest
@testable import Loi

final class CorrectionLearningTests:XCTestCase {
    func testDeleteThenTypeWaitsUntilSpellingSettles() throws {
        let original="Mình dùng tai lịt hôm nay."
        var tracker=try XCTUnwrap(CorrectionTracker(inserted:original,valueAfterInsertion:"Prefix: "+original+" End",time:0))
        _ = tracker.observe("Prefix: Mình dùng  hôm nay. End",time:1)
        if case .suggestion = tracker.observe("Prefix: Mình dùng  hôm nay. End",time:2.2) { XCTFail("Deletion is not a word mapping") }
        _ = tracker.observe("Prefix: Mình dùng Tail hôm nay. End",time:2.3)
        _ = tracker.observe("Prefix: Mình dùng Tailwind hôm nay. End",time:2.7)
        if case .suggestion = tracker.observe("Prefix: Mình dùng Tailwind hôm nay. End",time:3.2) { XCTFail("Still typing") }
        guard case .suggestion(let correction)=tracker.observe("Prefix: Mình dùng Tailwind hôm nay. End",time:3.8) else { return XCTFail("Missing stable correction") }
        XCTAssertEqual(correction.original,"tai lịt"); XCTAssertEqual(correction.replacement,"Tailwind")
        if case .suggestion = tracker.observe("Prefix: Mình dùng Tailwind hôm nay. End",time:5) { XCTFail("Do not repeat a suggestion") }
    }
    func testScopeRejectsOtherTextAndAmbiguousInsertion() throws {
        XCTAssertNil(CorrectionTracker(inserted:"same",valueAfterInsertion:"same same",time:0))
        var tracker=try XCTUnwrap(CorrectionTracker(inserted:"Dùng foo.",valueAfterInsertion:"Trước Dùng foo. Sau",time:0))
        guard case .outOfScope=tracker.observe("Khác Dùng bar. Sau",time:2) else { return XCTFail("Outside text changed") }
    }
    func testAppendingOrReplacingWholeSentenceDoesNotLearnVocabulary() throws {
        var tracker=try XCTUnwrap(CorrectionTracker(inserted:"một hai ba bốn năm sáu",valueAfterInsertion:"một hai ba bốn năm sáu",time:0))
        _ = tracker.observe("một hai ba bốn năm sáu thêm ý mới",time:1)
        if case .suggestion = tracker.observe("một hai ba bốn năm sáu thêm ý mới",time:3) { XCTFail("Continuation is not a correction") }
        _ = tracker.observe("viết lại toàn bộ câu khác hẳn",time:4)
        if case .suggestion = tracker.observe("viết lại toàn bộ câu khác hẳn",time:6) { XCTFail("Not a local spelling correction") }
    }
    func testConfirmedMappingWinsAndDoesNotDuplicateAliases() {
        let correction=Correction(original:"tai lịt",replacement:"Tailwind")
        let entries=[DictionaryEntry(canonical:"Wrong",aliases:["tai lịt"]),DictionaryEntry(canonical:"Tailwind",aliases:["TAI LỊT"],enabled:false)]
        let once=DictionaryLearning.applying(correction,to:entries)
        let twice=DictionaryLearning.applying(correction,to:once)
        XCTAssertEqual(twice.count,2); XCTAssertEqual(twice[1].aliases.count,1); XCTAssertTrue(twice[1].enabled)
        XCTAssertEqual(TextTools.applyDictionary("Dùng tai lịt hôm nay.",entries:twice),"Dùng Tailwind hôm nay.")
    }
    @MainActor func testOnlySavePersistsMappingAndReloadAppliesIt() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:root) }
        let store=LocalStore(root:root),state=AppState(replayMode:true,store:LocalStore(root:root))
        state.pendingCorrection=Correction(original:"tai lịt",replacement:"Tailwind")
        state.dismissCorrection()
        XCTAssertNil(store.load([DictionaryEntry].self,"dictionary.json"))
        state.pendingCorrection=Correction(original:"tai lịt",replacement:"Tailwind")
        state.saveCorrection()
        XCTAssertNil(state.pendingCorrection)
        let reloaded=try XCTUnwrap(store.load([DictionaryEntry].self,"dictionary.json"))
        XCTAssertEqual(TextTools.applyDictionary("tai lịt",entries:reloaded),"Tailwind")
    }
}
