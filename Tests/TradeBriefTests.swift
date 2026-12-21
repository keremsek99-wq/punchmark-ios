import Foundation
import XCTest
@testable import PunchMark

final class TradeBriefTests: XCTestCase {
    private var clock: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "America/New_York")!
        return value
    }

    private func day(_ offset: Int, hour: Int = 0) -> Date {
        let base = clock.date(from: DateComponents(year: 2026, month: 3, day: 7, hour: hour))!
        return clock.date(byAdding: .day, value: offset, to: base)!
    }

    private func brief(_ site: Site, window: BriefWindow = .active) -> TradeBriefs {
        TradeBriefs(site: site, window: window, now: day(0, hour: 12), calendar: clock)
    }

    func testSamplePartitionsByTradeAndSkipsClosedWork() throws {
        let sample = try Site.sample()
        let groups = TradeBriefs(site: sample, window: .active, now: Date())
        XCTAssertEqual(groups.lists.map(\.id), ["Stoneworks", "Joinery"])
        let list = try XCTUnwrap(groups.lists.first)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.late, 1)
        XCTAssertTrue(list.text.contains("#002 Repair chipped tile"))
        XCTAssertTrue(list.text.contains("Urgent · In progress"))
        XCTAssertFalse(list.text.contains("#001"))
        XCTAssertFalse(list.text.contains("#003"))
    }

    func testSharedTextDoesNotExportPrivateDataOrOtherTrades() throws {
        var site = Site(name: "North", client: "Private client", inspector: "Inspector name")
        let photo = UUID()
        try site.put(Finding(title: "Fix\nhinge", location: "Room\n34", assignee: "A",
                             notes: "Secret detail", response: "Private reply", before: [photo]))
        try site.put(Finding(title: "Other work", location: "West", assignee: "B"))
        let text = try XCTUnwrap(brief(site).lists.first(where: { $0.id == "A" })).text
        XCTAssertTrue(text.contains("#001 Fix hinge\nRoom 34\nNo due date"))
        for value in [site.client, site.inspector, photo.uuidString, "Secret detail", "Private reply", "Other work", "West"] {
            XCTAssertFalse(text.contains(value))
        }
    }

    func testLocalDeadlinesIncludePastAndStopAtMidnightAcrossDST() throws {
        var site = Site(name: "West")
        let dates: [Date?] = [day(-1), day(0, hour: 23), day(1), day(6, hour: 23), day(7), nil]
        for date in dates {
            try site.put(Finding(title: "Repair", location: "Hall", assignee: "A", dueDate: date))
        }
        let today = try XCTUnwrap(brief(site, window: .today).lists.first)
        XCTAssertEqual(today.count, 2)
        XCTAssertEqual(today.late, 1)
        XCTAssertTrue(today.text.contains("#002"))
        XCTAssertFalse(today.text.contains("#003"))
        let week = try XCTUnwrap(brief(site, window: .week).lists.first)
        XCTAssertEqual(week.count, 4)
        XCTAssertTrue(week.text.contains("#004"))
        XCTAssertFalse(week.text.contains("#005"))
        XCTAssertEqual(brief(site).lists.first?.count, 6)
    }

    func testUnassignedWorkExcludedAndSimilarTradeNamesKeptSeparate() throws {
        var site = Site(name: "Build")
        for trade in [" ", "  Glass  ", "Glass", "GLASS", ""] {
            try site.put(Finding(title: "Seal", location: "Windows", assignee: trade))
        }
        try site.put(Finding(title: "Finish", location: "Kitchen", status: .closed))
        let groups = brief(site)
        XCTAssertEqual(groups.unassignedCount, 2)
        XCTAssertEqual(groups.lists.count, 2)
        XCTAssertEqual(groups.lists.first(where: { $0.id == "Glass" })?.count, 2)
        XCTAssertEqual(groups.lists.first(where: { $0.id == "GLASS" })?.count, 1)
        XCTAssertTrue(brief(site, window: .today).lists.isEmpty)
        XCTAssertEqual(brief(site, window: .today).unassignedCount, 2)
    }

    func testSortByLocalDayThenPriorityThenNumber() throws {
        var site = Site(name: "B")
        let rows: [(Date?, FindingPriority)] = [
            (nil, .urgent), (day(0), .normal), (day(0, hour: 23), .urgent),
            (day(-1), .normal), (day(0, hour: 2), .normal)
        ]
        for (date, priority) in rows {
            try site.put(Finding(title: "Check", location: "B", assignee: "Joinery",
                                 priority: priority, dueDate: date))
        }
        let body = try XCTUnwrap(brief(site).lists.first).text
        let labels = body.components(separatedBy: "\n").filter { $0.hasPrefix("#") }.map { String($0.prefix(4)) }
        XCTAssertEqual(labels, ["#004", "#003", "#002", "#005", "#001"])
    }

    func testReassignCloseAndReopenPreserveNumberAndRefreshScope() throws {
        var site = Site(name: "West")
        var item = Finding(title: "Repaint", location: "Roof", assignee: "First")
        try site.put(item)
        item.assignee = "Second"
        try site.put(item)
        XCTAssertEqual(brief(site).lists.map(\.id), ["Second"])
        item.status = .closed
        try site.put(item)
        XCTAssertTrue(brief(site).lists.isEmpty)
        item.status = .underway
        try site.put(item)
        let copy = site
        XCTAssertTrue(try XCTUnwrap(brief(site).lists.first).text.contains("#001 Repaint"))
        XCTAssertEqual(site, copy)
    }
}
