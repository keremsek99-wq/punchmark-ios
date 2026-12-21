import XCTest
import Foundation
import PDFKit
@testable import PunchMark

final class ReportTests: XCTestCase {
    private func project() throws -> Site {
        var site = Site(name: "Test project")
        try site.put(Finding(title: "East wall", location: "Room 1", assignee: "A"))
        try site.put(Finding(title: "West wall", location: "Room 2", assignee: "A", status: .closed))
        try site.put(Finding(title: "Private leak", location: "Room 3", assignee: "B"))
        return site
    }

    func testTradesIntersectCurrentFilterAndRejectForeignRows() throws {
        let site = try project()
        let visible = [site.findings[0], site.findings[2], Finding(title: "Foreign", location: "Other")]
        var scope = ReportScope(site: site, visible: visible)
        XCTAssertEqual(scope.source, .visible)
        XCTAssertEqual(scope.selected(site: site, visible: visible).count, 2)
        scope.trade = .only("A")
        XCTAssertEqual(scope.selected(site: site, visible: visible).map(\.number), [1])
        scope.source = .project
        XCTAssertEqual(scope.selected(site: site, visible: visible).map(\.number), [1, 2])
    }

    func testNeverFallBackToAllWhenFilterIsEmpty() throws {
        let site = try project()
        let scope = ReportScope(site: site, visible: [])
        XCTAssertTrue(scope.selected(site: site, visible: []).isEmpty)
        let folder = FileManager.default.temporaryDirectory
        let empty = InspectionPDF(site: site, scope: scope.label, rows: [], folder: folder)
        XCTAssertThrowsError(try ReportPreviewFile(empty))
    }

    func testScopedCSVIncludesDueAndIgnoresOtherTrades() throws {
        let site = try project()
        var scope = ReportScope(site: site, visible: site.findings)
        scope.trade = .only("A")
        var selected = scope.selected(site: site, visible: site.findings)
        let due = Date()
        selected[0].dueDate = due
        selected[0].priority = .urgent
        selected[0].response = "  =Sum(1,2)"
        let csv = RegisterFile(rows: selected).csv
        XCTAssertTrue(csv.contains(ReportDates.day(due)))
        XCTAssertTrue(csv.contains("\"Urgent\""))
        XCTAssertTrue(csv.contains("\"'  =Sum(1,2)\""))
        XCTAssertFalse(csv.contains("Private leak"))
    }

    func testSummaryAndAllDetailsRespectScope() throws {
        let site = try project()
        let file = try ReportPreviewFile(InspectionPDF(site: site, scope: "Trade A",
                                                       rows: site.findings.filter { $0.assignee == "A" },
                                                       folder: FileManager.default.temporaryDirectory,
                                                       preparedBy: "Test inspector",
                                                       signature: [[.zero, CGPoint(x: 1, y: 1)]]))
        let document = try XCTUnwrap(PDFDocument(url: file.url))
        XCTAssertEqual(document.pageCount, 3)
        let content = try XCTUnwrap(document.string)
        XCTAssertTrue(content.contains("Finding register"))
        XCTAssertTrue(content.contains("Test inspector"))
        XCTAssertEqual(content.components(separatedBy: "INSPECTOR SIGNATURE").count, 2)
        XCTAssertTrue(content.contains("East wall"))
        XCTAssertTrue(content.contains("West wall"))
        XCTAssertFalse(content.contains("Private leak"))
        withExtendedLifetime(file) {}
    }

    func testLongNotesContinueOnNextPagesAndPreviewIsRetired() throws {
        let site = try project()
        var row = site.findings[0]
        row.notes = String(repeating: "Line\n", count: 72) + "ENDINITIAL"
        row.response = String(repeating: "Check\n", count: 41) + "ENDFOLLOWUP"
        let report = InspectionPDF(site: site, scope: "Long notes", rows: [row],
                                   folder: FileManager.default.temporaryDirectory)
        var preview: ReportPreviewFile? = try ReportPreviewFile(report)
        let url = try XCTUnwrap(preview?.url)
        do {
            let document = try XCTUnwrap(PDFDocument(url: url))
            let content = try XCTUnwrap(document.string)
            XCTAssertGreaterThan(document.pageCount, 1)
            XCTAssertTrue(content.contains("ENDINITIAL"))
            XCTAssertTrue(content.contains("ENDFOLLOWUP"))
        }
        preview = nil
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
