import Foundation
import XCTest
@testable import PunchMark

final class WalkFilterTests: XCTestCase {
    private let date = Date(timeIntervalSince1970: 1_800_000_000)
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
