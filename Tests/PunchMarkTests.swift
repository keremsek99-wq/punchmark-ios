import XCTest
import Foundation
import PDFKit
@testable import PunchMark

final class PunchMarkTests: XCTestCase {
    @MainActor
    func testQuickCaptureDoesNotPersistAbandonedOrInvalidWalk() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let ledger = PunchLedger(directory: root)
        let start = PunchStart(newProjectIn: [])
        XCTAssertTrue(ledger.sites.isEmpty)
        XCTAssertThrowsError(try ledger.record(start.finding, original: start.finding,
                                              siteID: start.siteID, newSite: start.newSite))
        var item = start.finding
        item.title = "Repair chip"
        item.location = "Lobby"
        let key = UUID()
        item.before = [key]
        XCTAssertThrowsError(try ledger.record(item, original: start.finding, siteID: start.siteID,
                                              newSite: start.newSite))
        XCTAssertTrue(PunchLedger(directory: root).sites.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledger.file(key).path))
    }

    @MainActor
    func testQuickCaptureCommitsProjectFindingAndPhotoOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let ledger = PunchLedger(directory: root)
        let start = PunchStart(newProjectIn: [])
        var item = start.finding
        item.title = CaptureDefaults.repairs[0]
        item.location = CaptureDefaults.areas[0]
        let photo = UUID()
        item.before = [photo]
        let result = try ledger.record(item, original: start.finding, siteID: start.siteID,
                                       newSite: start.newSite, photos: [photo: Data([12,34])])
        XCTAssertTrue(result.milestone)
        XCTAssertEqual(result.finding.label, "#001")
        XCTAssertThrowsError(try ledger.record(item, original: start.finding, siteID: start.siteID,
                                              newSite: start.newSite))
        let second = CaptureDefaults.next(after: result.finding)
        var edited = second
        edited.title = "Align door"
        _ = try ledger.record(edited, original: second, siteID: start.siteID)
        let reopened = PunchLedger(directory: root)
        XCTAssertEqual(reopened.sites.count, 1)
        XCTAssertEqual(reopened.site(start.siteID)?.findings.map(\.number), [1, 2])
        XCTAssertEqual(try Data(contentsOf: reopened.file(photo)), Data([12,34]))
    }

    func testSuggestedProjectAndRecentChoicesDoNotCollide() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let start = PunchStart(newProjectIn: [], now: date)
        let opening = try XCTUnwrap(start.newSite)
        let next = PunchStart(newProjectIn: [opening], now: date)
        XCTAssertEqual(next.newSite?.name, opening.name + " (2)")
        XCTAssertEqual(CaptureDefaults.suggestions(["LObby", "Roof"], adding: ["Lobby", "Hallway"]),
                       ["LObby", "Roof", "Hallway"])
    }

    @MainActor
    func testSampleActionsAndEditsNeverQualifyForReview() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let ledger = PunchLedger(directory: root)
        let sample = try Site.sample()
        try ledger.save(sample)
        var follow = sample.findings[0]
        follow.status = .closed
        XCTAssertFalse(try ledger.record(follow, original: sample.findings[0], siteID: sample.id).milestone)
        let add = Finding(title: "Fix leak", location: "Kitchen")
        XCTAssertFalse(try ledger.record(add, original: add, siteID: sample.id).milestone)
        var real = Site(name: "East")
        try real.put(Finding(title: "Fix leak", location: "Lobby"))
        try ledger.save(real)
        var edit = real.findings[0]
        edit.notes = "Check tomorrow"
        let changed = try ledger.record(edit, original: real.findings[0], siteID: real.id)
        XCTAssertFalse(changed.milestone)
        var repair = changed.finding
        repair.status = .closed
        XCTAssertTrue(try ledger.record(repair, original: changed.finding, siteID: real.id).milestone)
        XCTAssertThrowsError(try ledger.record(edit, original: real.findings[0], siteID: real.id))
        XCTAssertEqual(ledger.site(real.id)?.closedCount, 1)
    }

    func testProjectQueuePrioritizesRealOverdueAndUrgentWork() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var late = Site(name: "Late")
        var urgent = Site(name: "Urgent")
        var done = Site(name: "Complete")
        var normal = Site(name: "Active")
        let yesterday = now.addingTimeInterval(-86400)
        try late.put(Finding(title: "Late task", location: "Hall", dueDate: yesterday))
        try late.put(Finding(title: "Other task", location: "Lobby", priority: .urgent))
        try urgent.put(Finding(title: "Urgent", location: "Hall", priority: .urgent))
        try done.put(Finding(title: "Closed", location: "Hall", status: .closed, dueDate: yesterday))
        try normal.put(Finding(title: "Task", location: "Hall"))
        let sorted = ProjectWork.ordered([try Site.sample(), normal, done, urgent, late], now: now)
        XCTAssertEqual(sorted.map(\.id), [late.id, urgent.id, normal.id, done.id])
        XCTAssertEqual(sorted.first?.first?.title, "Late task")
        XCTAssertEqual(sorted.last?.late, 0)
    }

    @MainActor
    func testQuickCaptureFailureRollsBackNewPhotoAndRegister() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let ledger = PunchLedger(directory: root)
        let file = root.appendingPathComponent("projects-v1.json")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let start = PunchStart(newProjectIn: [])
        let key = UUID()
        var item = start.finding
        item.title = "Repair"
        item.location = "Hall"
        item.before = [key]
        XCTAssertThrowsError(try ledger.record(item, original: start.finding, siteID: start.siteID,
                                               newSite: start.newSite, photos: [key: Data([1])]))
        XCTAssertTrue(ledger.sites.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ledger.file(key).path))
        XCTAssertTrue(PunchLedger(directory: root).locked)
    }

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

    func testFreeEditionHoldsOneOwnProjectAndIgnoresTheSample() throws {
        let sample = try Site.sample()
        let own = Site(name: "Pier")
        XCTAssertFalse(PunchMarkApp.reachedLimit([], unlocked: false))
        XCTAssertFalse(PunchMarkApp.reachedLimit([sample], unlocked: false))
        XCTAssertTrue(PunchMarkApp.reachedLimit([sample, own], unlocked: false))
        XCTAssertFalse(PunchMarkApp.reachedLimit([own, Site(name: "Loft")], unlocked: true))
    }
}
