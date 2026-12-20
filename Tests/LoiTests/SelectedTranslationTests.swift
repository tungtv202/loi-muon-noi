import XCTest
@testable import Loi

final class SelectedTranslationTests:XCTestCase {
    func testSelectionExtractsUTF16AndRejectsEmptyOversizedOrConflictingAttributes() {
        let value="🙂 Trước Chưa deploy 401. Sau"
        let range=(value as NSString).range(of:"Chưa deploy 401.")
        let cf=CFRange(location:range.location,length:range.length)
        XCTAssertEqual(SelectedTranslationText.source(selected:nil,value:value,range:cf),"Chưa deploy 401.")
        XCTAssertNil(SelectedTranslationText.source(selected:"Sai",value:value,range:cf))
        XCTAssertNil(SelectedTranslationText.source(selected:nil,value:value,range:CFRange(location:0,length:0)))
        XCTAssertNil(SelectedTranslationText.source(selected:String(repeating:"a",count:8001),value:nil,range:nil))
        XCTAssertEqual(SelectedTranslationText.source(selected:"Nội dung chỉ đọc",value:nil,range:nil),"Nội dung chỉ đọc")
        XCTAssertNil(SelectedTranslationText.source(selected:"  \n",value:nil,range:nil))
    }
    @MainActor func testVerifiedTranslationReplacesSelectionOnceWithoutCopy() async throws {
        var field="Trước Chưa deploy 401. Sau",copies=0,pastes=0
        let range=(field as NSString).range(of:"Chưa deploy 401.")
        let result=try await SelectedTranslationFlow.run(source:"Chưa deploy 401.",translate:{_ in "Do not deploy 401."},verify:{_,_ in true},replace:{text in
            pastes += 1; field=InsertionText.expected(before:field,range:CFRange(location:range.location,length:range.length),text:text)!;return true
        },copy:{_ in copies += 1;return true})
        XCTAssertEqual(field,"Trước Do not deploy 401. Sau");XCTAssertEqual(pastes,1);XCTAssertEqual(copies,0)
        XCTAssertTrue(result.inserted);XCTAssertFalse(result.copied)
    }
    @MainActor func testReadOnlyOrChangedSelectionCopiesWithoutReplacingSource() async throws {
        var copied=""
        let result=try await SelectedTranslationFlow.run(source:"Chưa triển khai.",translate:{_ in "Not deployed yet."},verify:{_,_ in true},replace:{_ in false},copy:{copied=$0;return true})
        XCTAssertEqual(copied,"Not deployed yet.");XCTAssertFalse(result.inserted);XCTAssertTrue(result.copied)
    }
    @MainActor func testBadNumbersOrMeaningCannotReplaceOrCopy() async throws {
        for output in ["Deploy 403.","Deploy 401."] {
            var changed=false
            do {
                _ = try await SelectedTranslationFlow.run(source:"Không deploy 401.",translate:{_ in output},verify:{_,_ in false},replace:{_ in changed=true;return true},copy:{_ in changed=true;return true})
                XCTFail("Unsafe translation should fail")
            } catch { XCTAssertFalse(changed) }
        }
    }
    @MainActor func testCancellationBeforeVerificationCannotMutate() async throws {
        var changed=false
        let task=Task { @MainActor in
            try await SelectedTranslationFlow.run(source:"Xin chào",translate:{_ in try await Task.sleep(nanoseconds:1_000_000_000);return "Hello"},verify:{_,_ in true},replace:{_ in changed=true;return true},copy:{_ in changed=true;return true})
        }
        task.cancel()
        do {_ = try await task.value;XCTFail("Expected cancellation")}catch is CancellationError {}catch {XCTFail("Unexpected error")}
        XCTAssertFalse(changed)
    }
    func testLegacyConfigUsesG515CompatibleShortcutAndCustomSettingPersists() throws {
        var config=Configuration()
        XCTAssertEqual(config.effectiveTranslationShortcut.key,17)
        XCTAssertEqual(config.effectiveTranslationShortcut.modifiers,0x1100)
        var json=try XCTUnwrap(JSONSerialization.jsonObject(with:JSONEncoder().encode(config)) as? [String:Any])
        json.removeValue(forKey:"translationShortcut")
        let legacy=try JSONDecoder().decode(Configuration.self,from:JSONSerialization.data(withJSONObject:json))
        XCTAssertEqual(legacy.effectiveTranslationShortcut,.translationDefault)
        config.translationShortcut=Shortcut(key:17,modifiers:0x1200,label:"⌃⇧T")
        XCTAssertEqual(try JSONDecoder().decode(Configuration.self,from:JSONEncoder().encode(config)).effectiveTranslationShortcut,config.translationShortcut)
    }
    func testDirectionUsesSurroundingProse() {
        XCTAssertEqual(SelectionLanguage.detect("Bạn review pull request trên GitHub giúp mình nhé."),.vietnamese)
        XCTAssertEqual(SelectionLanguage.detect("Can you send the report to Hà Nội tomorrow?"),.english)
        XCTAssertEqual(SelectionLanguage.detect("Please fix `đơn_hàng` before release."),.english)
        XCTAssertNil(SelectionLanguage.detect("https://example.com/abc 123"))
        XCTAssertNil(SelectionLanguage.detect("`let x = 123`"))
    }
    func testUntranslatedCodeOrEchoIsNotDelivered() {
        XCTAssertFalse(SelectedTranslationText.safeNumbers(original:"API",translated:" api "))
        XCTAssertFalse(SelectedTranslationText.safeNumbers(original:"hello",translated:""))
    }
    func testRealGatewayReverseAndMixedSelection() async throws {
        let env=ProcessInfo.processInfo.environment
        guard env["LOI_SELECTION_GPU"] == "1",let token=env["LOI_TEST_TOKEN"] else {throw XCTSkip("Explicit máy chủ integration")}
        var config=Configuration();config.gatewayURL=env["LOI_TEST_GATEWAY_URL"] ?? config.gatewayURL
        let api=ModelAPI(config:config,key:token)
        let inputs=["Please do not deploy Docker until all 12 tests pass.","Can you send the report to Hà Nội tomorrow?","Bạn review pull request trên GitHub giúp mình nhé.","Hello, how are you?"]
        var outputs=[String]()
        for (index,source) in inputs.enumerated() {
            let translated=try await api.translateSelection(source)
            outputs.append(translated)
            XCTAssertTrue(SelectedTranslationText.safeNumbers(original:source,translated:translated),translated)
            let verified=try await api.verifySelectionTranslation(original:source,translated:translated)
            XCTAssertTrue(verified,translated)
            let lower=translated.lowercased()
            switch index {
            case 0: XCTAssertTrue(translated.contains("Docker") && lower.contains("12") && (lower.contains("đừng") || lower.contains("không") || lower.contains("chưa")),translated)
            case 1: XCTAssertTrue(lower.contains("báo cáo") && lower.contains("mai"),translated)
            case 2: XCTAssertTrue(lower.contains("github") && lower.contains("review") && (lower.contains("please") || lower.contains("you")),translated)
            default: XCTAssertTrue(lower.contains("khỏe") || lower.contains("khoẻ") || lower.contains("thế nào"),translated)
            }
        }
        let wrongDirection=try await api.verifySelectionTranslation(original:inputs[0],translated:"Do not deploy Docker before all 12 tests pass.")
        XCTAssertFalse(wrongDirection)
        if let path=env["LOI_REVERSE_REPORT"] {try JSONEncoder().encode(outputs).write(to:URL(fileURLWithPath:path),options:.atomic)}
    }
    func testRealGatewayTranslationPreservesNegationNumbersAndTerms() async throws {
        let env=ProcessInfo.processInfo.environment
        guard env["LOI_SELECTION_GPU"] == "1",let token=env["LOI_TEST_TOKEN"] else {throw XCTSkip("Explicit máy chủ integration")}
        var config=Configuration();config.gatewayURL=env["LOI_TEST_GATEWAY_URL"] ?? config.gatewayURL
        let api=ModelAPI(config:config,key:token)
        let original="Mình chưa sửa xong lỗi đăng nhập API trả về 401. Đừng deploy Docker lên production hôm nay; chiều nay mình sẽ cập nhật lại."
        let translated=try await api.translateSelection(original)
        XCTAssertTrue(SelectedTranslationText.safeNumbers(original:original,translated:translated))
        XCTAssertTrue(translated.contains("401"));XCTAssertTrue(translated.contains("Docker"))
        let valid=try await api.verifySelectionTranslation(original:original,translated:translated)
        XCTAssertTrue(valid)
        let wrong="The API login issue returning 401 is fixed. Deploy Docker to production today."
        let invalid=try await api.verifySelectionTranslation(original:original,translated:wrong)
        XCTAssertFalse(invalid)
        if let path=env["LOI_SELECTION_REPORT"] {try JSONSerialization.data(withJSONObject:["original":original,"translated":translated,"verified":valid,"rejectsWrongMeaning":!invalid],options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:path),options:.atomic)}
    }
}
