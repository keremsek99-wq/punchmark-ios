import XCTest
import Foundation
import UIKit
@testable import PunchMark

final class WorkbookTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    /// Independent reader for the classic, uncompressed records produced here.
    /// Walk the central directory, then verify every local offset and payload.
    private func parts(_ url: URL) throws -> [String: Data] {
        let file = try Data(contentsOf: url)
        func number(_ p: Int, _ width: Int = 4) throws -> Int {
            guard p >= 0 && p + width <= file.count else { throw CocoaError(.fileReadCorruptFile) }
            return (0..<width).reduce(0) { $0 | (Int(file[p + $1]) << ($1 * 8)) }
        }
        let end = file.count - 22
        XCTAssertEqual(try number(end), 0x06054B50)
        let count = try number(end + 10, 2)
        var cursor = try number(end + 16)
        XCTAssertEqual(try number(end + 12) + cursor, end)
        var result: [String: Data] = [:]
        for _ in 0..<count {
            XCTAssertEqual(try number(cursor), 0x02014B50)
            let start = try number(cursor + 42)
            XCTAssertEqual(try number(start), 0x04034B50)
            XCTAssertEqual(try number(start + 8, 2), 0)
            let nameLength = try number(cursor + 28, 2)
            let size = try number(cursor + 24)
            let nameAt = start + 30
            let payload = nameAt + nameLength
            guard cursor + 46 + nameLength <= end, payload + size <= file.count else {
                throw CocoaError(.fileReadCorruptFile)
            }
            let name = String(decoding: file[nameAt..<payload], as: UTF8.self)
            XCTAssertEqual(name, String(decoding: file[(cursor + 46)..<(cursor + 46 + nameLength)], as: UTF8.self))
            let bytes = file.subdata(in: payload..<(payload + size))
            XCTAssertEqual(try number(cursor + 16), Int(WorkbookArchive.crc(bytes)))
            XCTAssertEqual(try number(start + 14), Int(WorkbookArchive.crc(bytes)))
            XCTAssertNil(result[name])
            result[name] = bytes
            if name.hasSuffix(".xml") || name.hasSuffix(".rels") {
                let parser = XMLParser(data: bytes)
                XCTAssertTrue(parser.parse(), "Invalid XML in \(name)")
            }
            cursor += 46 + nameLength
        }
        XCTAssertEqual(cursor, end)
        return result
    }

    func testStandardCRCAndExcelDate() throws {
        XCTAssertEqual(WorkbookArchive.crc(Data("123456789".utf8)), 0xCBF43926)
        let date = Date(timeIntervalSince1970: 23 * 3600)
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 3 * 3600))
        XCTAssertEqual(PunchWorkbook.serial(date, dayOnly: true, zone: zone), 25570)
        XCTAssertEqual(PunchWorkbook.serial(date, dayOnly: false, zone: zone), 25570 + 2.0 / 24, accuracy: 1e-8)
    }

    func testFilteredRegisterKeepsOriginalNumberAndLiteralText() throws {
        let folder = try temporaryDirectory()
        var site = Site(name: "Tower & lobby")
        try site.put(Finding(title: "Private issue", location: "Unit 10", assignee: "Other trade", before: [UUID()]))
        var visible = Finding(title: "=2+2", location: "A < B", assignee: "Masonry",
                              notes: "İğne & çekiç\u{1} _x0041_\nLevel 1")
        visible.priority = .urgent
        visible.dueDate = Date(timeIntervalSince1970: 86400)
        try site.put(visible)
        let target = folder.appendingPathComponent("report.xlsx")
        try PunchWorkbook(site: site, scope: "Masonry", rows: [site.findings[1]], folder: folder).render(to: target)
        let entries = try parts(target)
        let sheet = String(decoding: try XCTUnwrap(entries["xl/worksheets/sheet1.xml"]), as: UTF8.self)
        XCTAssertTrue(sheet.contains("#002"))
        XCTAssertTrue(sheet.contains("A &lt; B"))
        XCTAssertTrue(sheet.contains("İğne &amp; çekiç _x005F_x0041_"))
        XCTAssertTrue(sheet.contains("=2+2"))
        XCTAssertTrue(sheet.contains("Urgent"))
        XCTAssertTrue(sheet.contains("A4:O5"))
        XCTAssertTrue(sheet.contains("state=\"frozen\""))
        XCTAssertFalse(sheet.contains("<f>"))
        XCTAssertFalse(entries.keys.contains { $0.contains("drawing") || $0.contains("media") })
        for bytes in entries.values {
            let xml = String(decoding: bytes, as: UTF8.self)
            XCTAssertFalse(xml.contains("Private issue"))
            XCTAssertFalse(xml.contains("Other trade"))
            XCTAssertFalse(xml.contains(site.findings[0].id.uuidString))
        }
    }

    @MainActor
    func testScopedThumbnailsKeepBeforeAndAfterPaired() async throws {
        let folder = try temporaryDirectory()
        let a = UUID(), b = UUID(), excluded = UUID()
        let jpg = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 40)).jpegData(withCompressionQuality: 0.8) {
            UIColor.orange.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
        }
        for id in [a, b, excluded] { try jpg.write(to: folder.appendingPathComponent(id.uuidString + ".jpg")) }
        var site = Site(name: "West Wing")
        try site.put(Finding(title: "Check seal", location: "Kitchen", before: [a, UUID()], after: [b]))
        try site.put(Finding(title: "Private", location: "Office", before: [excluded]))
        let url = folder.appendingPathComponent("evidence.xlsx")
        try PunchWorkbook(site: site, scope: "Kitchen", rows: [site.findings[0]], folder: folder).render(to: url)
        let entries = try parts(url)
        let imagePaths = entries.keys.filter { $0.hasPrefix("xl/media/") }
        XCTAssertEqual(imagePaths.count, 2)
        for path in imagePaths {
            let data = try XCTUnwrap(entries[path])
            XCTAssertNotNil(UIImage(data: data))
        }
        let sheet = String(decoding: try XCTUnwrap(entries["xl/worksheets/sheet2.xml"]), as: UTF8.self)
        XCTAssertTrue(sheet.contains("Photo unavailable"))
        XCTAssertTrue(sheet.contains("A4:H6"))
        let drawing = String(decoding: try XCTUnwrap(entries["xl/drawings/drawing1.xml"]), as: UTF8.self)
        XCTAssertTrue(drawing.contains("<xdr:col>2</xdr:col>"))
        XCTAssertTrue(drawing.contains("<xdr:col>3</xdr:col>"))
        XCTAssertEqual(drawing.components(separatedBy: "<xdr:twoCellAnchor ").count - 1, 2)
    }

    func testFailedArchiveDoesNotLeavePartialFiles() throws {
        let folder = try temporaryDirectory()
        let output = folder.appendingPathComponent("fault.xlsx")
        XCTAssertThrowsError(try WorkbookArchive.write(to: output) { archive in
            try archive.xml("xl/workbook.xml", "<workbook/>")
            throw WorkbookArchive.Failure.tooLarge
        })
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
}
