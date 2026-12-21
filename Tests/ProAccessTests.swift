import XCTest
@testable import PunchMark

final class ProAccessTests: XCTestCase {
    private func proof(_ id: String = ProCatalog.id, validType: Bool = true, revoked: Bool = false) -> ProRights.Receipt {
        .init(productID: id, nonConsumable: validType, revoked: revoked)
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
