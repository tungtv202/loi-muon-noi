import XCTest
@testable import Loi

final class InsertionTests:XCTestCase {
    func testPasteVerificationUsesUTF16SelectionAndPreservesSurroundingText() {
        let before="😀 sửa ở đây!",range=CFRange(location:3,length:3)
        XCTAssertEqual(InsertionText.expected(before:before,range:range,text:"TypeScript"),"😀 TypeScript ở đây!")
        XCTAssertTrue(InsertionText.confirmed(before:before,range:range,after:"😀 TypeScript ở đây!",text:"TypeScript"))
        XCTAssertFalse(InsertionText.confirmed(before:before,range:range,after:"TypeScript",text:"TypeScript"))
    }
    func testUnchangedOrUnavailableEditorDoesNotReportSuccessfulPaste() {
        XCTAssertFalse(InsertionText.confirmed(before:"câu cũ",range:nil,after:"câu cũ",text:"câu cũ"))
        XCTAssertFalse(InsertionText.confirmed(before:"",range:nil,after:nil,text:"Lời"))
        XCTAssertTrue(InsertionText.confirmed(before:"",range:nil,after:"Lời",text:"Lời"))
    }
    func testInvalidRangesDoNotCrashOrConfirmDelivery() {
        for range in [CFRange(location:-1,length:1),CFRange(location:99,length:1),CFRange(location:0,length:Int.max)] {
            XCTAssertNil(InsertionText.expected(before:"abc",range:range,text:"Lời"))
            XCTAssertFalse(InsertionText.confirmed(before:"abc",range:range,after:"Lời",text:"Lời"))
        }
    }
    func testWebEditorCanNormalizeTrailingNonbreakingSpaceAfterPaste() {
        XCTAssertTrue(InsertionText.confirmed(before:"prefix:\u{00a0}",range:CFRange(location:8,length:0),after:"prefix: Lời.",text:"Lời."))
        XCTAssertFalse(InsertionText.confirmed(before:"prefix: ",range:nil,after:"prefix:\u{00a0}",text:"prefix:"))
    }
}
