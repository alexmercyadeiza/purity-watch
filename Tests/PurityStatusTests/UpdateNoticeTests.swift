import XCTest
@testable import PurityStatus

final class UpdateNoticeTests: XCTestCase {
    func status(updating: Bool = false, checked: Date? = Date(timeIntervalSince1970: 100), error: String? = nil) -> FeedStatus {
        FeedStatus(running: true, updating: updating, mergedCount: 507398, sources: [
            .init(name: "HaGeZi", count: 80619, published: .distantPast, checked: checked, error: error),
            .init(name: "OISD", count: 492600, published: .distantPast, checked: checked, error: nil)
        ], nextCheck: nil, manualCheckAvailableAt: .distantPast, storageError: nil)
    }
    func testNeverAnnouncesInFlightOrBundledOnlyLists() {
        XCTAssertNil(UpdateNotice.completed(status(updating: true)))
        XCTAssertNil(UpdateNotice.completed(status(checked: nil)))
    }
    func testRepeatedPollsHaveSameIdentityButFreshCheckChangesIdentity() throws {
        let first = try XCTUnwrap(UpdateNotice.completed(status()))
        XCTAssertEqual(first, UpdateNotice.completed(status()))
        let later = try XCTUnwrap(UpdateNotice.completed(status(checked: Date(timeIntervalSince1970: 200))))
        XCTAssertNotEqual(first.revision, later.revision)
        XCTAssertEqual(first.title, later.title) // unchanged rules still get a check-completion notice
        XCTAssertTrue(first.body.contains("checked successfully"))
    }
    func testPartialFailureDoesNotClaimSuccessAndRecoveryIsNewEvent() throws {
        let failed = try XCTUnwrap(UpdateNotice.completed(status(error: "Offline")))
        XCTAssertTrue(failed.title.contains("needs attention"))
        XCTAssertTrue(failed.body.contains("HaGeZi could not update"))
        XCTAssertFalse(failed.body.contains("successfully"))
        XCTAssertNotEqual(failed.revision, UpdateNotice.completed(status())?.revision)
    }
}
