import XCTest
import AppKit
@testable import Loi

final class DictationFinalizerTests:XCTestCase {
    @MainActor func testRejectedRewriteStillAutomaticallyInsertsRecognizedText() async {
        for rewrite in ["Deploy 403.","Không deploy 401 hôm nay."] {
            var deliveries:[String]=[]
            let output=await DictationFinalizer.finish(original:"Không deploy 401.",entries:[],polish:true,automatically:true,
                rewrite:{ _ in rewrite },verify:{ _,_ in false },insert:{ deliveries.append($0); return true })
            XCTAssertEqual(deliveries,["Không deploy 401."])
            XCTAssertTrue(output.inserted)
            XCTAssertEqual(output.text,deliveries.first)
            XCTAssertFalse(output.notice.isEmpty)
        }
    }
    @MainActor func testTextServiceFailureStillInsertsDictionaryCorrectedOriginal() async {
        for failVerifier in [false,true] {
            var deliveries:[String]=[]
            let output=await DictationFinalizer.finish(original:"À dùng filescript.",entries:[DictionaryEntry(canonical:"TypeScript",aliases:["filescript"])],polish:true,automatically:true,
                rewrite:{ text in if !failVerifier { throw URLError(.cannotConnectToHost) }; return "Dùng TypeScript." },
                verify:{ _,_ in throw URLError(.timedOut) },insert:{ deliveries.append($0); return true })
            XCTAssertEqual(deliveries,["À dùng TypeScript."])
            XCTAssertTrue(output.inserted)
            XCTAssertFalse(output.notice.isEmpty)
        }
    }
    @MainActor func testAcceptedEditIsInsertedOnceAndUnchangedTextNeedsNoVerifier() async {
        for edited in ["À mình chưa deploy.","Mình chưa deploy."] {
            var deliveries:[String]=[],verifications=0
            let output=await DictationFinalizer.finish(original:"À mình chưa deploy.",entries:[],polish:true,automatically:true,
                rewrite:{ _ in edited },verify:{ _,_ in verifications += 1; return true },insert:{ deliveries.append($0); return true })
            XCTAssertEqual(deliveries,[edited]); XCTAssertTrue(output.inserted); XCTAssertEqual(output.notice,"")
            XCTAssertEqual(verifications,edited.hasPrefix("À") ? 0:1)
        }
    }
    @MainActor func testReplayOrDisabledAutomaticDeliveryDoesNotTouchInput() async {
        let output=await DictationFinalizer.finish(original:"Giữ nguyên.",entries:[],polish:false,automatically:false,
            rewrite:{ _ in XCTFail("No editing requested"); return "" },verify:{ _,_ in XCTFail("No editing requested"); return false },
            insert:{ _ in XCTFail("Replay or automatic insertion disabled"); return true })
        XCTAssertFalse(output.inserted); XCTAssertEqual(output.text,"Giữ nguyên.")
    }
    @MainActor func testUnavailableTargetRetainsTextWithoutDuplicateInsertion() async {
        var attempts=0
        let output=await DictationFinalizer.finish(original:"Giữ nguyên.",entries:[],polish:false,automatically:true,
            rewrite:{ $0 },verify:{ _,_ in true },insert:{ _ in attempts += 1; return false })
        XCTAssertEqual(attempts,1); XCTAssertFalse(output.inserted); XCTAssertEqual(output.text,"Giữ nguyên.")
    }
    @MainActor func testMissingInputCopiesFinalResultBeforeClosingHUD() async {
        let board=NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("Nội dung clipboard trước",forType:.string)
        let hud=HUDPresentation(); hud.show(); hud.update(phase:"editing")
        var order:[String]=[]
        let output=await DictationFinalizer.finish(original:"À không deploy 401.",entries:[],polish:true,automatically:true,
            rewrite:{ _ in "Deploy 403." },verify:{ _,_ in false },insert:{ _ in order.append("insert-failed"); return false },
            fallbackCopy:{ order.append("copy"); return ClipboardResult.write($0,to:board) },completed:{
                XCTAssertEqual(board.string(forType:.string),"À không deploy 401.")
                order.append("close"); hud.dismiss()
            })
        XCTAssertFalse(output.inserted); XCTAssertTrue(output.copied)
        XCTAssertEqual(order,["insert-failed","copy","close"])
        XCTAssertFalse(hud.isVisible)
        XCTAssertEqual(board.string(forType:.string),output.text)
    }
    @MainActor func testSuccessfulInsertionClosesImmediatelyWithoutReplacingClipboard() async {
        let board=NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.setString("Giữ clipboard",forType:.string)
        var closed=false
        let output=await DictationFinalizer.finish(original:"Xin chào.",entries:[],polish:false,automatically:true,
            rewrite:{$0},verify:{ _,_ in true },insert:{ _ in true },
            fallbackCopy:{ _ in XCTFail("Successful insertion must not replace clipboard"); return false },completed:{closed=true})
        XCTAssertTrue(output.inserted); XCTAssertFalse(output.copied); XCTAssertTrue(closed)
        XCTAssertEqual(board.string(forType:.string),"Giữ clipboard")
    }
    @MainActor func testCancelledEditingCannotReplaceClipboardOrCloseNewHUD() async {
        let task=Task { @MainActor in
            await DictationFinalizer.finish(original:"Xin chào.",entries:[],polish:true,automatically:true,
                rewrite:{ _ in try await Task.sleep(nanoseconds:1_000_000_000); return "Xin chào." },verify:{ _,_ in true },
                insert:{ _ in XCTFail("Cancelled"); return true },fallbackCopy:{ _ in XCTFail("Cancelled"); return true },
                completed:{XCTFail("Cancelled")})
        }
        task.cancel()
        let output=await task.value
        XCTAssertFalse(output.inserted); XCTAssertFalse(output.copied)
    }
}
