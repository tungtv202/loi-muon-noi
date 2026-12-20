import XCTest
@testable import Loi

final class MeetingExportTests:XCTestCase {
    private let zone=TimeZone(secondsFromGMT:7*3600)!
    private func record()->MeetingRecord {
        var record=MeetingRecord()
        record.date=ISO8601DateFormatter().date(from:"2026-12-31T18:05:00Z")!
        return record
    }
    func testRecordingStartTimeUsesCalendarYearLocalTimeAndZeroPadding() {
        let filename=MeetingExportName.filename(record(),title:"Java 27 — xác thực API",timeZone:zone)
        XCTAssertEqual(filename,"java-27-xac-thuc-api-2027-01-01-0105.md")
        XCTAssertEqual(MeetingExportName.filename(record(),title:"API",timeZone:TimeZone(secondsFromGMT:0)!),"api-2026-12-31-1805.md")
    }
    func testUnsafePathCharactersBecomeASingleSafeEditableFilename() {
        let filename=MeetingExportName.filename(record(),title:"../../Đổi: tên / API?\n\u{0}script",timeZone:zone)
        XCTAssertEqual(filename,"doi-ten-api-script-2027-01-01-0105.md")
        XCTAssertFalse(filename.contains("/")); XCTAssertFalse(filename.contains(".."))
    }
    func testFallsBackToContentWhenNameIsGenericAndToDefaultWhenEmpty() {
        var record=record()
        XCTAssertEqual(MeetingExportName.filename(record,timeZone:zone),"bien-ban-cuoc-hop-2027-01-01-0105.md")
        var run=TranscriptionRun(model:"large-v3",gatewayURL:"",gatewayInstance:"")
        run.notes.points=[EvidenceItem(text:"Triển khai Docker và PostgreSQL",segmentIDs:["one"])]
        record.runs=[run]; record.activeRunID=run.id
        XCTAssertEqual(MeetingExportName.filename(record,timeZone:zone),"bien-ban-cuoc-hop-2027-01-01-0105.md")
    }
    func testLongSuggestionsKeepTheEntireTimestampAndExtension() {
        let filename=MeetingExportName.filename(record(),title:String(repeating:"VeryLongProductName ",count:60),timeZone:zone)
        XCTAssertLessThanOrEqual(filename.count,100)
        XCTAssertTrue(filename.hasSuffix("-2027-01-01-0105.md"))
        XCTAssertEqual(MeetingExportName.filename(record(),title:"///",timeZone:zone),"bien-ban-cuoc-hop-2027-01-01-0105.md")
    }
    func testCustomMeetingNameNeedsNoGatewayAndContextIsBounded() async throws {
        var record=record(); record.title="Đánh giá bảo mật API"
        var config=Configuration(); config.gatewayURL="http://127.0.0.1:1/v1"
        let title=try await ModelAPI(config:config,key:"").suggestMeetingExportTitle(record)
        XCTAssertEqual(title,record.title)
        var run=TranscriptionRun(model:"large-v3",gatewayURL:"",gatewayInstance:"")
        run.notes.overview=String(repeating:"Nội dung cuộc họp ",count:1000)
        record.runs=[run]; record.activeRunID=run.id
        XCTAssertLessThanOrEqual(MeetingExportName.context(record).count,6000)
    }
}
