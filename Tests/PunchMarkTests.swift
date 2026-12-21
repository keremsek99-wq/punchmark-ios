import XCTest
import Foundation
import PDFKit
@testable import PunchMark

final class PunchMarkTests: XCTestCase {
    func testNumbersStayStableAcrossRemovalAndRevisit() throws {
        var site = try Site.sample()
        site.findings.remove(at: 1)
        var revisit = site.findings[0]
        revisit.number = 500
        revisit.status = .closed
        revisit.response = "Cleared"
        try site.put(revisit)
        try site.put(Finding(title: "Trim", location: "Hallway"))
        XCTAssertEqual(site.findings.map(\.number), [1, 3, 4])
        XCTAssertEqual(site.openCount, 1)
        XCTAssertEqual(site.closedCount, 2)
        XCTAssertTrue(site.findings[0].matches("cleARED"))
        XCTAssertTrue(site.findings[2].matches("#004"))
        XCTAssertFalse(site.findings[1].matches("Trim"))
    }

    func testInvalidFindingDoesNotConsumeNumber() throws {
        var site = Site(name: "Building A")
        XCTAssertThrowsError(try site.put(Finding(title: "   ", location: "Hallway")))
        XCTAssertThrowsError(try site.put(Finding(title: "Missing trim", location: "\n ")))
        XCTAssertEqual(site.nextNumber, 1)
        XCTAssertEqual(site.fraction, 0)
    }

    func testRegisterEscapesQuotesAndProtectsSpreadsheetImports() {
        XCTAssertEqual(RegisterFile.cell("Door \"A\""), "\"Door \"\"A\"\"\"")
        XCTAssertEqual(RegisterFile.cell("=2+2"), "\"'=2+2\"")
        XCTAssertEqual(RegisterFile.cell("  @formula"), "\"'  @formula\"")
        XCTAssertTrue(RegisterFile(rows: [Finding(title: "Edge, chip", location: "Bay")]).csv.contains("\"Edge, chip\""))
    }

    @MainActor
    func testDiskReopenAndPhotoLifecycle() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let ledger = PunchLedger(directory: root)
        var site = Site(name: "Unit 14")
        let first = UUID(), second = UUID()
        var item = Finding(title: "Seal edge", location: "Bathroom", before: [first])
        try site.put(item)
        try ledger.save(site, photos: [first: Data([1, 2, 3])])
        let reopened = PunchLedger(directory: root)
        XCTAssertEqual(reopened.sites, [site])
        let firstPhoto = reopened.file(first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstPhoto.path))
        item.before = [second]
        try site.put(item)
        try reopened.save(site, photos: [second: Data([4, 5])])
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstPhoto.path))
        let secondPhoto = reopened.file(second)
        XCTAssertEqual(try Data(contentsOf: secondPhoto), Data([4, 5]))
        try reopened.remove(site.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: secondPhoto.path))
        let finalState = PunchLedger(directory: root)
        XCTAssertTrue(finalState.sites.isEmpty)
        XCTAssertFalse(finalState.locked)
    }

    @MainActor
    func testUnreadableIndexNeverReplaced() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let url = root.appendingPathComponent("projects-v1.json")
        let damaged = Data("interrupted".utf8)
        try damaged.write(to: url)
        let ledger = PunchLedger(directory: root)
        XCTAssertTrue(ledger.locked)
        XCTAssertThrowsError(try ledger.save(Site(name: "New")))
        XCTAssertEqual(try Data(contentsOf: url), damaged)
    }

    func testReportIncludesOnlySelectedFindings() throws {
        let site = try Site.sample()
        let selected = site.findings.filter { $0.assignee == "Joinery" }
        let directory = FileManager.default.temporaryDirectory
        let url = directory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try InspectionPDF(site: site, scope: "Joinery", rows: selected, folder: directory).render(to: url)
        let report = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertEqual(report.pageCount, 1)
        let content = try XCTUnwrap(report.string)
        XCTAssertTrue(content.contains("Align cabinet doors"))
        XCTAssertFalse(content.contains("Repair chipped tile"))
    }
}
