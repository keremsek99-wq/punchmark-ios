import XCTest
@testable import PunchMark

final class ProAccessTests: XCTestCase {
    private func proof(_ id: String = ProCatalog.id, validType: Bool = true, revoked: Bool = false) -> ProRights.Receipt {
        .init(productID: id, nonConsumable: validType, revoked: revoked)
    }

    func testPendingSurvivesDismissAndEmptyRefreshUntilApproval() {
        var state = ProRights(expectedID: ProCatalog.id)
        let first = state.beginRefresh()
        state.complete([], request: first)
        state.markPending()
        let refresh = state.beginRefresh()
        state.complete([], request: refresh)
        XCTAssertTrue(state.awaitingApproval)
        XCTAssertFalse(state.allowsPurchase)
        XCTAssertFalse(state.unlocked)
        XCTAssertFalse(state.consume(proof("different.product")))
        XCTAssertTrue(state.awaitingApproval)
        XCTAssertTrue(state.consume(proof()))
        XCTAssertFalse(state.awaitingApproval)
        XCTAssertTrue(state.unlocked)
        state.markPending()
        XCTAssertFalse(state.awaitingApproval)
    }

    func testDeclineOnlyRestoresTheOptionToBuy() {
        var state = ProRights(expectedID: ProCatalog.id)
        let first = state.beginRefresh()
        state.complete([], request: first)
        state.markPending()
        state.acknowledgeDecline()
        XCTAssertFalse(state.unlocked)
        XCTAssertTrue(state.allowsPurchase)
        state.markPending()
        let second = state.beginRefresh()
        state.complete([proof()], request: second)
        XCTAssertTrue(state.unlocked)
        XCTAssertFalse(state.awaitingApproval)
        XCTAssertFalse(state.allowsPurchase)
    }

    func testReviewsPauseForPendingOrdersAndAfterOfferCloses() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var quiet = ReviewQuietTime()
        XCTAssertTrue(quiet.allowsReview(at: now, pending: false))
        XCTAssertFalse(quiet.allowsReview(at: now, pending: true))
        quiet.pause(at: now)
        XCTAssertFalse(quiet.allowsReview(at: now.addingTimeInterval(899), pending: false))
        quiet.pause(at: now.addingTimeInterval(60))
        XCTAssertFalse(quiet.allowsReview(at: now.addingTimeInterval(900), pending: false))
        XCTAssertTrue(quiet.allowsReview(at: now.addingTimeInterval(960), pending: false))
        XCTAssertFalse(quiet.allowsReview(at: now.addingTimeInterval(961), pending: true))
    }

    func testNoPricePromptBeforeLocalCheck() {
        var state = ProRights(expectedID: ProCatalog.id)
        XCTAssertFalse(state.allowsPurchase)
        XCTAssertFalse(state.unlocked)
        let request = state.beginRefresh()
        state.complete([], request: request)
        XCTAssertTrue(state.allowsPurchase)
    }

    func testWrongProductTypeOrUnverifiedCannotUnlock() {
        var state = ProRights(expectedID: ProCatalog.id)
        XCTAssertFalse(state.consume(proof("different.product")))
        XCTAssertFalse(state.consume(proof(validType: false)))
        XCTAssertFalse(state.consume(nil))
        XCTAssertFalse(state.unlocked)
    }

    func testDeliverRestoreRevokeAndRepurchase() {
        var state = ProRights(expectedID: ProCatalog.id)
        let request = state.beginRefresh()
        state.complete([proof("other"), proof()], request: request)
        XCTAssertTrue(state.unlocked)
        XCTAssertFalse(state.allowsPurchase)
        XCTAssertTrue(state.consume(proof(revoked: true)))
        XCTAssertFalse(state.unlocked)
        XCTAssertTrue(state.consume(proof()))
        XCTAssertTrue(state.unlocked)
        XCTAssertFalse(state.consume(proof("other", revoked: true)))
        XCTAssertTrue(state.unlocked)
    }

    func testLateRefreshCannotOverwritePurchaseOrRevocation() {
        var state = ProRights(expectedID: ProCatalog.id)
        let first = state.beginRefresh()
        _ = state.consume(proof())
        state.complete([], request: first)
        XCTAssertTrue(state.unlocked)
        let second = state.beginRefresh()
        _ = state.consume(proof(revoked: true))
        state.complete([proof()], request: second)
        XCTAssertFalse(state.unlocked)
    }

    func testCurrentSnapshotRemovesStaleAccessAndIgnoresRevokedItems() {
        var state = ProRights(expectedID: ProCatalog.id)
        _ = state.consume(proof())
        let older = state.beginRefresh()
        let latest = state.beginRefresh()
        state.complete([proof(revoked: true), proof("other")], request: latest)
        state.complete([proof()], request: older)
        XCTAssertFalse(state.unlocked)
        _ = state.consume(proof())
        let empty = state.beginRefresh()
        state.complete([], request: empty)
        XCTAssertFalse(state.unlocked)
    }
}

final class ReviewHistoryTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 1_700_000_000)
    private let day: TimeInterval = 86_400

    func testFirstDayAndRapidDuplicatesNeverPrompt() {
        var h = ReviewHistory()
        XCTAssertTrue(h.complete(at: epoch))
        XCTAssertFalse(h.complete(at: epoch.addingTimeInterval(2)))
        XCTAssertFalse(h.complete(at: epoch.addingTimeInterval(-50)))
        XCTAssertEqual(h.completions, 1)
        for i in 1...3 { h.complete(at: epoch.addingTimeInterval(Double(i * 60))) }
        XCTAssertFalse(h.eligible(version: "1", at: epoch.addingTimeInterval(day - 1)))
        XCTAssertTrue(h.eligible(version: "1", at: epoch.addingTimeInterval(day)))
    }

    func testCompletionsSurviveRelaunchAndDoNotDependOnResults() throws {
        var h = ReviewHistory()
        for offset in [0.0, 120, day] { h.complete(at: epoch.addingTimeInterval(offset)) }
        let now = epoch.addingTimeInterval(day + 60)
        XCTAssertFalse(h.eligible(version: "1", at: now))
        let data = try JSONEncoder().encode(h)
        var restored = try JSONDecoder().decode(ReviewHistory.self, from: data)
        XCTAssertEqual(h, restored)
        restored.complete(at: now)
        XCTAssertTrue(restored.eligible(version: "1", at: now))
        XCTAssertFalse(restored.eligible(version: "", at: now))
    }

    func testMultiLessonSessionUsesActualCompletionTimesAndRejectsDuplicates() {
        var h = ReviewHistory()
        let times = [80.0, 7, 5, 20, 70, 130, 300].map { epoch.addingTimeInterval($0) }
        let end = epoch.addingTimeInterval(200)
        XCTAssertTrue(h.addSession(times, ending: end))
        XCTAssertEqual(h.completions, 3)
        XCTAssertEqual(h.firstUse, epoch.addingTimeInterval(5))
        XCTAssertEqual(h.lastUse, epoch.addingTimeInterval(130))
        XCTAssertFalse(h.addSession(times, ending: end))
        XCTAssertFalse(h.addSession([], ending: end))
    }

    func testCooldownVersionAndRollingYearLimits() {
        var h = ReviewHistory()
        // The first eligible review requires a full day of previous usage.
        h.complete(at: epoch)
        for i in 0...2 {
            let now = epoch.addingTimeInterval(Double(i * 120 + 1) * day)
            for j in 0..<4 { h.complete(at: now.addingTimeInterval(Double(j - 3) * 60)) }
            if i > 0 {
                XCTAssertFalse(h.eligible(version: String(i - 1), at: now))
                XCTAssertFalse(h.eligible(version: String(i), at: now.addingTimeInterval(-1)))
            }
            XCTAssertTrue(h.eligible(version: String(i), at: now))
            h.requested(version: String(i), at: now)
            XCTAssertEqual(h.completions, 0)
        }
        for i in 0..<4 { h.complete(at: epoch.addingTimeInterval(360 * day + Double(i) * 60)) }
        XCTAssertFalse(h.eligible(version: "3", at: epoch.addingTimeInterval(361 * day)))
        XCTAssertTrue(h.eligible(version: "3", at: epoch.addingTimeInterval(366 * day)))
        XCTAssertFalse(h.eligible(version: "2", at: epoch.addingTimeInterval(500 * day)))
    }
}

final class ProFirstOfferTests: XCTestCase {
    @MainActor func testFirstOfferNeedsAPriceAndShowsOnce() {
        func allowed(seen: Bool = false, checked: Bool = true, unlocked: Bool = false,
                     waiting: Bool = false, priced: Bool = true) -> Bool {
            ProFirstOffer.allowed(seen: seen, checked: checked, unlocked: unlocked, waiting: waiting, priced: priced)
        }
        XCTAssertTrue(allowed())
        XCTAssertFalse(allowed(seen: true))
        XCTAssertFalse(allowed(checked: false))
        XCTAssertFalse(allowed(unlocked: true))
        XCTAssertFalse(allowed(waiting: true))
        XCTAssertFalse(allowed(priced: false))
    }
}
