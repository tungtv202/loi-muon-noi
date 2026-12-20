import XCTest
import AppKit
@testable import Loi

final class PasteTransactionTests:XCTestCase {
    @MainActor func testCopyBetweenSnapshotAndPublishIsNotReplaced() async {
        let board=NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        board.setString("Original",forType:.string)
        let transaction=PasteTransaction(text:"Dictation",board:board)
        board.clearContents();board.setString("Newer copy",forType:.string)
        let outcome=await transaction.deliver(inject:{XCTFail("Clipboard changed");return true},verify:{.pending})
        XCTAssertEqual(outcome,.injectionFailed)
        XCTAssertFalse(transaction.copyFallback("Dictation"))
        transaction.restore()
        XCTAssertEqual(board.string(forType:.string),"Newer copy")
    }
    @MainActor func testSlowConsumerGetsTranscriptOnceAndCleanupPreservesAllTypes() async throws {
        let board=NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        let rtf=Data("{\\rtf1 original}".utf8),custom=NSPasteboard.PasteboardType("test.loi.extra")
        let first=NSPasteboardItem(),second=NSPasteboardItem()
        first.setString("Original",forType:.string); first.setData(rtf,forType:.rtf)
        second.setData(Data([1,2,3]),forType:custom)
        board.writeObjects([first,second])
        let transaction=PasteTransaction(text:"Tiếng Việt TypeScript",board:board)
        var injected=0
        let editor=NSTextView(frame:.zero)
        editor.isRichText=false
        let result=await transaction.deliver(timeout:1.5,inject:{
            injected += 1
            Task { @MainActor in
                try? await Task.sleep(nanoseconds:650_000_000)
                XCTAssertTrue(editor.readSelection(from:board))
            }
            return true
        },verify:{ editor.string == "Tiếng Việt TypeScript" ? .confirmed:.pending })
        XCTAssertEqual(result,.verified); XCTAssertEqual(injected,1)
        XCTAssertEqual(editor.string,"Tiếng Việt TypeScript")
        // Completion does not wait for clipboard cleanup's grace period.
        XCTAssertEqual(board.string(forType:.string),editor.string)
        try await Task.sleep(nanoseconds:350_000_000)
        XCTAssertEqual(board.pasteboardItems?.count,2)
        XCTAssertEqual(board.string(forType:.string),"Original")
        XCTAssertEqual(board.pasteboardItems?.first?.data(forType:.rtf),rtf)
        XCTAssertEqual(board.pasteboardItems?.last?.data(forType:custom),Data([1,2,3]))
    }
    @MainActor func testUserCopyWinsOverRestoreAndFailedPasteFallback() async {
        let board=NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        board.setString("Original",forType:.string)
        let transaction=PasteTransaction(text:"Dictation",board:board)
        let result=await transaction.deliver(inject:{
            board.clearContents(); board.setString("User just copied",forType:.string)
            return true
        },verify:{.pending})
        XCTAssertEqual(result,.clipboardChanged)
        XCTAssertFalse(transaction.copyFallback("Dictation"))
        transaction.restore()
        XCTAssertEqual(board.string(forType:.string),"User just copied")
    }
    @MainActor func testReadReceiptAloneCannotClaimSuccessAndFallbackBecomesPlainText() async {
        let board=NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        board.setString("Original",forType:.string)
        let transaction=PasteTransaction(text:"Result",board:board)
        let result=await transaction.deliver(timeout:0.03,inject:{
            XCTAssertEqual(board.string(forType:.string),"Result")
            return true
        },verify:{.pending})
        XCTAssertEqual(result,.unverified)
        XCTAssertTrue(transaction.copyFallback("Result"))
        transaction.restore()
        XCTAssertTrue(board.types?.contains(.string) == true)
        XCTAssertFalse(board.types?.contains(where:{$0.rawValue.contains("ConcealedType") || $0.rawValue.contains("TransientType")}) == true)
        XCTAssertEqual(board.string(forType:.string),"Result")
    }
    @MainActor func testCancellationDoesNotInjectTwiceOrOverwriteNewerClipboard() async throws {
        let board=NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        let transaction=PasteTransaction(text:"Old result",board:board)
        var injections=0
        let task=Task { @MainActor in
            await transaction.deliver(inject:{injections += 1; return true},verify:{.pending})
        }
        try await Task.sleep(nanoseconds:50_000_000)
        task.cancel()
        let outcome=await task.value
        XCTAssertEqual(outcome,.cancelled); XCTAssertEqual(injections,1)
        XCTAssertFalse(transaction.copyFallback("Old result"))
        board.clearContents(); board.setString("Newer copy",forType:.string)
        transaction.restore()
        XCTAssertEqual(board.string(forType:.string),"Newer copy")
    }
    @MainActor func testNewSessionSnapshotsOriginalRatherThanPreviousTranscript() async {
        let board=NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        board.setString("Original",forType:.string)
        let first=PasteTransaction(text:"One",board:board)
        let a=await first.deliver(inject:{true},verify:{.confirmed})
        XCTAssertEqual(a,.verified)
        let second=PasteTransaction(text:"Two",board:board)
        let b=await second.deliver(inject:{true},verify:{.confirmed})
        XCTAssertEqual(b,.verified)
        first.restore()
        XCTAssertEqual(board.string(forType:.string),"Two")
        second.restore()
        XCTAssertEqual(board.string(forType:.string),"Original")
    }
    @MainActor func testInvalidSessionNeverPublishesOrInjects() async {
        let board=NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        board.setString("Original",forType:.string)
        let transaction=PasteTransaction(text:"Cancelled",board:board)
        let result=await transaction.deliver(inject:{XCTFail("Must not inject"); return true},verify:{.confirmed},isCurrent:{false})
        XCTAssertEqual(result,.cancelled)
        transaction.restore()
        XCTAssertEqual(board.string(forType:.string),"Original")
    }
    @MainActor func testPendingOldPasteCannotReadNextSessionsPayload() async {
        let board=NSPasteboard.withUniqueName(); defer { board.releaseGlobally() }
        let first=PasteTransaction(text:"One",board:board)
        _=await first.deliver(timeout:0,inject:{true},verify:{.pending})
        let second=PasteTransaction(text:"Two",board:board)
        let result=await second.deliver(inject:{XCTFail("Prior paste still pending");return true},verify:{.confirmed})
        XCTAssertEqual(result,.injectionFailed)
        XCTAssertFalse(second.copyFallback("Two"))
        XCTAssertEqual(board.string(forType:.string),"One")
        first.restore(); second.restore()
    }
}
