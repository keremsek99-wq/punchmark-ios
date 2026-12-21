import Foundation
import CoreTransferable
import UniformTypeIdentifiers
import ImageIO

struct PunchWorkbook: Transferable {
    let site: Site
    let scope: String
    let rows: [Finding]
    let folder: URL

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: UTType(filenameExtension: "xlsx") ?? .spreadsheet) { file in
            let fm = FileManager.default
            let container = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try fm.createDirectory(at: container, withIntermediateDirectories: false,
                                   attributes: [.protectionKey: FileProtectionType.complete])
            defer { try? fm.removeItem(at: container) }
            let url = container.appendingPathComponent("PunchMark-register.xlsx")
            try file.render(to: url)
            return try Data(contentsOf: url, options: .mappedIfSafe)
        }.suggestedFileName("PunchMark-register.xlsx")
    }

    private typealias XML = WorkbookXML

    // Excel's 1900 calendar for modern dates. Use local civil components so
    // midnight and a DST offset do not shift a due date to an adjacent day.
    static func serial(_ date: Date, dayOnly: Bool, zone: TimeZone = .current) -> Double {
        let seconds = floor(date.timeIntervalSince1970) + Double(zone.secondsFromGMT(for: date))
        let days = seconds / 86_400 + 25_569
        return dayOnly ? floor(days) : days
    }

    private static func dateCell(_ col: String, _ date: Date?, dayOnly: Bool = false) -> String {
        guard let date else { return XML.text(col, "", 14) }
        let serial = Self.serial(date, dayOnly: dayOnly)
        guard serial.isFinite, (61..<2958466).contains(serial) else {
            return XML.text(col, date.formatted(date: .abbreviated, time: .omitted), 14)
        }
        return XML.value(col, String(serial), dayOnly ? 7 : 8)
    }

    private static func statusStyle(_ status: FindingStatus) -> Int {
        switch status {
        case .open: return 10
        case .underway: return 11
        case .closed: return 9
        }
    }

    private func register(context: String) -> String {
        var body = ""
        for (i, row) in rows.enumerated() {
            let n = i + 5
            let style = i.isMultiple(of: 2) ? 5 : 6
            let lines = [row.notes, row.response].map { note in
                note.components(separatedBy: .newlines).reduce(0) { $0 + max(1, ($1.count + 32) / 33) }
            }.max() ?? 1
            let height = min(408, max(62, 15 * lines + 12))
            body += "<row r=\"\(n)\" ht=\"\(height)\" customHeight=\"1\">"
            body += XML.text("A\(n)", row.label, 12)
            body += XML.text("B\(n)", row.title, style)
            body += XML.text("C\(n)", row.location, style)
            body += XML.text("D\(n)", row.assignee.isEmpty ? "Unassigned" : row.assignee, style)
            body += XML.text("E\(n)", row.status.rawValue, Self.statusStyle(row.status))
            body += XML.text("F\(n)", row.priority.rawValue, row.priority == .urgent ? 13 : 14)
            body += Self.dateCell("G\(n)", row.dueDate, dayOnly: true)
            body += XML.value("H\(n)", String(row.before.count), 14)
            body += XML.value("I\(n)", String(row.after.count), 14)
            body += XML.text("J\(n)", row.notes, style)
            body += XML.text("K\(n)", row.response, style)
            body += Self.dateCell("L\(n)", row.created)
            body += Self.dateCell("M\(n)", row.updated)
            body += Self.dateCell("N\(n)", row.lastTransition)
            body += XML.text("O\(n)", row.id.uuidString, style)
            body += "</row>"
        }
        let closed = rows.filter { $0.status == .closed }.count
        let overdue = rows.filter { $0.overdue(at: Date()) }.count
        let summary = "\(rows.count) findings    /    \(rows.count - closed) active    /    \(closed) closed    /    \(overdue) overdue    ·    See Evidence for paired photos"
        return XML.sheet(caption: "PunchMark    /    " + site.name, context: context, summary: summary,
                         headers: ["ID", "Finding", "Location", "Assignee", "Status", "Priority", "Due date", "Before", "After",
                                   "Initial notes", "Follow-up", "Created", "Updated", "Status since", "Record ID"],
                         widths: [12, 38, 25, 25, 18, 15, 16, 13, 13, 43, 43, 23, 23, 23, 42],
                         lastRow: rows.count + 4, data: body)
    }

    func render(to url: URL) throws {
        let pairs = rows.reduce(0) { $0 + max($1.before.count, $1.after.count) }
        guard max(rows.count, pairs) <= 1_048_572 else { throw WorkbookArchive.Failure.tooLarge }
        // Only explicit rows supply details, counts and image keys. Do not
        // derive anything from the project's unfiltered register.
        let context = [scope, site.client, site.inspector, Date().formatted(date: .abbreviated, time: .shortened)]
            .filter { !$0.isEmpty }.joined(separator: "     /     ")
        try WorkbookArchive.write(to: url) { archive in
            try archive.xml("_rels/.rels", XML.relationships([("officeDocument", "xl/workbook.xml")]))
            try archive.xml("xl/workbook.xml", XML.workbook)
            try archive.xml("xl/_rels/workbook.xml.rels", XML.relationships([
                ("worksheet", "worksheets/sheet1.xml"), ("worksheet", "worksheets/sheet2.xml"), ("styles", "styles.xml")
            ]))
            try archive.xml("xl/styles.xml", XML.styles)
            try archive.xml("xl/worksheets/sheet1.xml", register(context: context))
            var evidence = WorkbookEvidence(folder: folder)
            for row in rows {
                try Task.checkCancellation()
                try evidence.append(row, to: archive)
            }
            try evidence.finish(in: archive, project: site.name, context: context)
            try archive.xml("[Content_Types].xml", XML.types(withDrawing: evidence.imageCount > 0))
        }
    }
}

private struct WorkbookEvidence {
    private typealias XML = WorkbookXML
    let folder: URL
    private var pictureXML = ""
    private var links = ""
    private var body = ""
    private var n = 4
    private var missing = 0
    private(set) var imageCount = 0

    init(folder: URL) { self.folder = folder }

    mutating func append(_ row: Finding, to archive: WorkbookArchive) throws {
        for index in 0..<max(row.before.count, row.after.count) {
            n += 1
            let style = n.isMultiple(of: 2) ? 5 : 6
            body += "<row r=\"\(n)\" ht=\"156\" customHeight=\"1\">"
            body += XML.text("A\(n)", row.label, 12)
            body += XML.text("B\(n)", row.title, style)
            let initial = try cell(row.before, at: index, before: true, archive: archive)
            let followUp = try cell(row.after, at: index, before: false, archive: archive)
            body += initial + followUp
            body += XML.text("E\(n)", row.location, style)
            body += XML.text("F\(n)", row.assignee.isEmpty ? "Unassigned" : row.assignee, style)
            body += XML.text("G\(n)", row.status.rawValue, 14)
            body += XML.value("H\(n)", String(index + 1), 14)
            body += "</row>"
        }
    }

    private mutating func cell(_ keys: [UUID], at index: Int, before: Bool, archive: WorkbookArchive) throws -> String {
        let address = (before ? "C" : "D") + String(n)
        guard keys.indices.contains(index) else { return XML.text(address, "No photo", 14) }
        let source = folder.appendingPathComponent(keys[index].uuidString + ".jpg")
        guard let photo = autoreleasepool(invoking: { Self.thumbnail(source) }) else {
            missing += 1
            return XML.text(address, "Photo unavailable", 13)
        }
        imageCount += 1
        let file = "photo\(imageCount).jpeg"
        try archive.add("xl/media/" + file, data: photo.bytes)
        links += XML.relationship(imageCount, kind: "image", target: "../media/" + file)
        pictureXML += Self.anchor(id: imageCount, col: before ? 2 : 3, row: n - 1, width: photo.width, height: photo.height)
        return XML.text(address, "", 14)
    }

    // Downsample directly from disk. Encoding the raster alone also avoids
    // carrying original camera and GPS metadata into a subcontractor handoff.
    private static func thumbnail(_ url: URL) -> (bytes: Data, width: Int, height: Int)? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 520
        ]
        let data = NSMutableData()
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary),
              let output = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        let props: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.8]
        CGImageDestinationAddImage(output, cg, props as CFDictionary)
        guard CGImageDestinationFinalize(output) else { return nil }
        return (data as Data, cg.width, cg.height)
    }

    private static func anchor(id: Int, col: Int, row: Int, width: Int, height: Int) -> String {
        let factor = min(260.0 / Double(width), 186.0 / Double(height))
        let w = max(Int(Double(width) * factor), 1)
        let h = max(Int(Double(height) * factor), 1)
        let x = (286 - w) / 2
        let y = (208 - h) / 2
        let unit = 9525  // DrawingML EMU per display pixel
        return """
        <xdr:twoCellAnchor editAs="twoCell">
        <xdr:from><xdr:col>\(col)</xdr:col><xdr:colOff>\(x * unit)</xdr:colOff><xdr:row>\(row)</xdr:row><xdr:rowOff>\(y * unit)</xdr:rowOff></xdr:from>
        <xdr:to><xdr:col>\(col)</xdr:col><xdr:colOff>\((x + w) * unit)</xdr:colOff><xdr:row>\(row)</xdr:row><xdr:rowOff>\((y + h) * unit)</xdr:rowOff></xdr:to>
        <xdr:pic><xdr:nvPicPr><xdr:cNvPr id="\(id)" name="Photo \(id)"/><xdr:cNvPicPr><a:picLocks noChangeAspect="1"/></xdr:cNvPicPr></xdr:nvPicPr>
        <xdr:blipFill><a:blip r:embed="rId\(id)"/><a:stretch><a:fillRect/></a:stretch></xdr:blipFill>
        <xdr:spPr><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></xdr:spPr></xdr:pic>
        <xdr:clientData/></xdr:twoCellAnchor>
        """
    }

    func finish(in archive: WorkbookArchive, project: String, context: String) throws {
        let summary = imageCount == 0 && missing == 0 ? "No photos attached to the selected findings."
            : "\(imageCount) thumbnails    /    \(missing) unavailable    ·    Images follow attachment order within each visit"
        let evidence = XML.sheet(caption: "Evidence    /    " + project, context: context, summary: summary,
                                 headers: ["ID", "Finding", "Before", "After", "Location", "Assignee", "Status", "Pair"],
                                 widths: [12, 34, 42, 42, 25, 25, 18, 12], lastRow: n, data: body,
                                 hasPictures: imageCount > 0)
        try archive.xml("xl/worksheets/sheet2.xml", evidence)
        guard imageCount > 0 else { return }
        try archive.xml("xl/worksheets/_rels/sheet2.xml.rels", XML.relationships([("drawing", "../drawings/drawing1.xml")]))
        try archive.xml("xl/drawings/drawing1.xml", """
        <xdr:wsDr xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing"
          xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="\(XML.relNS)">\(pictureXML)</xdr:wsDr>
        """)
        try archive.xml("xl/drawings/_rels/drawing1.xml.rels", "<Relationships xmlns=\"\(XML.packageNS)\">\(links)</Relationships>")
    }
}
