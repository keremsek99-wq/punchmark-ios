import Foundation
import XCTest
@testable import PunchMark

final class WalkFilterTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)
    func testFollowUpGroupsAreExclusiveAndUseLocalMidnight() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 10800)!
        let today = calendar.startOfDay(for: date)
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: today))
        var site = Site(name: "South")
        try site.put(Finding(title: "Seal", location: "Hall", priority: .urgent, dueDate: today.addingTimeInterval(-1)))
        try site.put(Finding(title: "Paint", location: "Lobby", priority: .urgent, dueDate: today))
        try site.put(Finding(title: "Trim", location: "Lobby", status: .underway, dueDate: tomorrow.addingTimeInterval(-1)))
        try site.put(Finding(title: "Stairs", location: "North", dueDate: tomorrow))
        try site.put(Finding(title: "Tile", location: "North"))
        try site.put(Finding(title: "Gutter", location: "West", status: .closed, priority: .urgent, dueDate: today))
        let groups = FollowUpItem.sections(in: [site, try Site.sample()], now: today, calendar: calendar)
        XCTAssertEqual(groups[.late]?.map { $0.item.number }, [1])
        XCTAssertEqual(groups[.urgent]?.map { $0.item.number }, [2])
        XCTAssertEqual(groups[.today]?.map { $0.item.number }, [3])
        XCTAssertEqual(groups[.upcoming]?.map { $0.item.number }, [4, 5])
        let next = FollowUpItem.sections(in: [site], now: tomorrow, calendar: calendar)
        XCTAssertEqual(next[.late]?.map { $0.item.number }, [1, 2, 3])
        XCTAssertEqual(next[.today]?.first?.item.number, 4)
    }

    func testFollowUpSearchPreservesProjectWhenNumbersRepeat() throws {
        var a = Site(name: "Tower A")
        var b = Site(name: "Tower B")
        try a.put(Finding(title: "Trim", location: "Hallway", assignee: "Joiner"))
        try b.put(Finding(title: "Trim", location: "Lobby", assignee: "Painter"))
        func hits(_ term: String) -> [UUID] {
            FollowUpItem.sections(in: [b, a], search: term, now: date)[.upcoming]?.map(\.siteID) ?? []
        }
        XCTAssertEqual(hits(" #001 "), [a.id, b.id])
        XCTAssertEqual(hits("tower B"), [b.id])
        XCTAssertEqual(hits("JOINER"), [a.id])
        XCTAssertEqual(hits("lobby"), [b.id])
        XCTAssertTrue(hits("Roof").isEmpty)
    }

    @MainActor
    func testFollowUpCloseOnlyRemovesTheSelectedFindingFromQueue() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let ledger = PunchLedger(directory: root)
        let photo = UUID()
        var a = Site(name: "A")
        var b = Site(name: "B")
        try a.put(Finding(title: "Repair", location: "Hall", notes: "Keep", before: [photo]))
        try b.put(Finding(title: "Repair", location: "Hall"))
        try ledger.save(a, photos: [photo: Data([4, 2])])
        try ledger.save(b)
        let selected = try XCTUnwrap(FollowUpItem.sections(in: ledger.sites)[.upcoming]?.first)
        XCTAssertEqual(selected.siteID, a.id)
        var edited = selected.item
        edited.status = .closed
        edited.response = "Fixed"
        _ = try ledger.record(edited, original: selected.item, siteID: selected.siteID)
        let after = PunchLedger(directory: root)
        let remaining = FollowUpItem.sections(in: after.sites)
        XCTAssertEqual(remaining[.upcoming]?.map(\.siteID), [b.id])
        XCTAssertEqual(after.site(b.id), b)
        let saved = try XCTUnwrap(after.site(a.id)?.findings.first)
        XCTAssertEqual(saved.events.map(\.status), [.open, .closed])
        XCTAssertEqual(saved.response, "Fixed")
        XCTAssertEqual(saved.notes, "Keep")
        XCTAssertEqual(try Data(contentsOf: after.file(photo)), Data([4, 2]))
    }

    func testRecheckIgnoresUnchangedRecord() throws {
        var site = Site(name: "A")
        try site.put(Finding(title: "Plaster", location: "H"), now: date)
        let start = date.addingTimeInterval(10)
        site.beginWalk(now: start)
        let prior = site.findings[0]
        try site.put(prior, now: start.addingTimeInterval(5))
        XCTAssertEqual(site.visitRows.count, 0)
        XCTAssertEqual(site.findings[0].updated, date)
        XCTAssertEqual(site.findings[0].events.count, 1)
    }
    func testCloseAndReopenPreserveHistory() throws {
        var site = Site(name: "Pier")
        var issue = Finding(title: "Door", location: "A")
        try site.put(issue, now: date)
        site.beginWalk(now: date.addingTimeInterval(1))
        issue.status = .closed
        try site.put(issue, now: date.addingTimeInterval(2))
        XCTAssertEqual(site.visitRows.map(\.number), [1])
        issue.status = .open
        try site.put(issue, now: date.addingTimeInterval(3))
        issue.notes = "Recheck"
        try site.put(issue, now: date.addingTimeInterval(4))
        XCTAssertEqual(site.findings[0].events.map(\.status), [.open,.closed,.open])
        XCTAssertEqual(site.findings[0].lastTransition, date.addingTimeInterval(3))
        site.beginWalk(now: date.addingTimeInterval(10))
        XCTAssertTrue(site.visitRows.isEmpty)
        XCTAssertEqual(site.findings[0].number, 1)
    }
    func testFilterIsIntersectionOfSearchTradeAndVisit() throws {
        var site = Site(name: "Bay")
        try site.put(Finding(title: "Trim", location: "Hall", assignee: "A"), now: date)
        site.beginWalk(now: date.addingTimeInterval(1))
        let next = date.addingTimeInterval(2)
        for (room, trade) in [("Hall","A"),("Hall","B"),("Bath","A")] {
            try site.put(Finding(title: "Fix", location: room, assignee: trade), now: next)
        }
        let query = WalkFilter(scope: .changes, assignee: "A", search: "HALL")
        XCTAssertEqual(query.results(in: site, now: next).map(\.number), [2])
        XCTAssertEqual(WalkFilter(scope: .changes).results(in: site).count,3)
        XCTAssertTrue(WalkFilter(assignee: "").results(in: site).isEmpty)
    }
    func testOverdueUsesDaysAndIgnoresClosed() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 10800)!
        var item = Finding()
        item.dueDate = cal.startOfDay(for: date)
        XCTAssertFalse(item.overdue(at: date, calendar: cal))
        XCTAssertTrue(item.overdue(at: date.addingTimeInterval(86400), calendar: cal))
        item.status = .closed
        XCTAssertFalse(item.overdue(at: date.addingTimeInterval(86400), calendar: cal))
    }
    func testUrgencyThenNumberSort() throws {
        var site = Site(name: "West")
        for n in 0..<4 {
            var f = Finding(title: "Item \(n)", location: "Home")
            if n == 1 { f.priority = .urgent }
            if n == 2 { f.dueDate = date.addingTimeInterval(-86400) }
            if n == 3 { f.status = .closed }
            try site.put(f, now: date)
        }
        XCTAssertEqual(WalkFilter().results(in: site, now: date).map(\.number), [3,2,1,4])
        XCTAssertEqual(WalkFilter(urgentFirst: false).results(in: site).map(\.number), [1,2,3,4])
    }
    func testDecodesOriginalRegisterWithoutNewFields() throws {
        var site = Site(name: "Old")
        try site.put(Finding(title: "Cabinet", location: "Kitchen", before: [UUID()]), now: date)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(site)) as? [String: Any])
        var rows = try XCTUnwrap(old["findings"] as? [[String: Any]])
        for key in ["events", "lastTransition", "priority", "dueDate"] { rows[0].removeValue(forKey: key) }
        old["findings"] = rows
        var restored = try JSONDecoder().decode(Site.self, from: JSONSerialization.data(withJSONObject: old))
        XCTAssertEqual(restored.findings.first?.before,site.findings.first?.before)
        XCTAssertEqual(restored.findings.first?.priority,.normal)
        XCTAssertTrue(restored.findings[0].events.isEmpty)
        XCTAssertNil(restored.walkStarted)
        try restored.put(Finding(title: "Trim", location: "Bath"))
        XCTAssertEqual(restored.findings.map(\.number),[1,2])
    }
}
