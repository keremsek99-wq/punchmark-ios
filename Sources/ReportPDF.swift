import Foundation
import UIKit
import ImageIO
import CoreText

enum ReportDates {
    static func day(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

enum ReportImage {
    private static func thumbnail(_ source: CGImageSource?, pixels: Int) -> UIImage? {
        guard let source else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        return UIImage(cgImage: image)
    }
    static func logo(_ bytes: Data) throws -> Data {
        let image = thumbnail(CGImageSourceCreateWithData(bytes as CFData, nil), pixels: 420)
        guard let data = image?.pngData() else { throw ReportError.unreadableLogo }
        return data
    }
    static func photo(_ url: URL, maxPixels: Int) -> UIImage? {
        thumbnail(CGImageSourceCreateWithURL(url as CFURL, nil), pixels: maxPixels)
    }
    static func draw(_ image: UIImage, inside area: CGRect) {
        guard image.size.width > 0, image.size.height > 0 else { return }
        let scale = min(area.width / image.size.width, area.height / image.size.height)
        let w = image.size.width * scale
        let h = image.size.height * scale
        image.draw(in: CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h))
    }
}

/// Immutable export snapshot. Never look up other findings during rendering.
struct InspectionPDF {
    let site: Site
    let scope: String
    let rows: [Finding]
    let folder: URL
    var preparedBy: String? = nil
    var logo: Data? = nil
    var signature: [[CGPoint]] = []
    var prepared = Date()

    func render(to url: URL) throws {
        guard !rows.isEmpty else { throw ReportError.noFindings }
        let job = ReportLayout(report: self)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [kCGPDFContextTitle as String: site.name + " / " + scope,
                               kCGPDFContextCreator as String: "PunchMark"]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792),
                                            format: format)
        try renderer.writePDF(to: url) { context in job.draw(in: context) }
        if job.invalidLayout {
            try? FileManager.default.removeItem(at: url)
            throw ReportError.previewFailed
        }
    }
}

/// Core Text reports how many UTF-16 code units actually fit in each frame.
/// Each lane continues independently instead of shrinking or clipping the notes.
private struct ReportNote {
    let typesetter: CTFramesetter
    let length: Int
    private(set) var position = 0
    var remaining: Bool { position < length }

    init(_ text: String, ink: UIColor) {
        let attributed = NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: 11.5), .foregroundColor: ink
        ])
        length = attributed.length
        typesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
    }

    mutating func printNext(_ rect: CGRect, in cg: CGContext) {
        guard remaining else { return }
        let area = CGPath(rect: CGRect(origin: .zero, size: rect.size), transform: nil)
        let frame = CTFramesetterCreateFrame(typesetter, CFRange(location: position, length: 0), area, nil)
        let visible = CTFrameGetVisibleStringRange(frame)
        cg.saveGState()
        cg.textMatrix = .identity
        cg.translateBy(x: rect.minX, y: rect.maxY)
        cg.scaleBy(x: 1, y: -1)
        CTFrameDraw(frame, cg)
        cg.restoreGState()
        position = visible.location + visible.length
    }
}

private final class ReportLayout {
    let report: InspectionPDF
    private let ink = UIColor(red: 0.08, green: 0.16, blue: 0.22, alpha: 1)
    private let gray = UIColor(red: 0.31, green: 0.39, blue: 0.44, alpha: 1)
    private let fog = UIColor(white: 0.955, alpha: 1)
    private let amber = UIColor(red: 1, green: 0.73, blue: 0.20, alpha: 1)
    private let green = UIColor(red: 0.01, green: 0.40, blue: 0.32, alpha: 1)
    private let rust = UIColor(red: 0.70, green: 0.20, blue: 0.12, alpha: 1)
    private let active: Int
    private let late: Int
    private let closed: Int
    private let prepared: String
    private var page = 0

    init(report: InspectionPDF) {
        self.report = report
        closed = report.rows.filter { $0.status == .closed }.count
        active = report.rows.count - closed
        late = report.rows.filter { $0.overdue(at: report.prepared) }.count
        prepared = report.prepared.formatted(date: .abbreviated, time: .shortened)
    }

    func draw(in pdf: UIGraphicsPDFRendererContext) {
        // Keep a short, single-item handoff on one page whenever its notes fit.
        if report.rows.count > 1 {
            for start in stride(from: 0, to: report.rows.count, by: 9) {
                autoreleasepool { summary(start, pdf) }
            }
        }
        for item in report.rows {
            autoreleasepool { detail(item, pdf) }
        }
    }

    private func box(_ area: CGRect, _ color: UIColor) {
        color.setFill()
        UIRectFill(area)
    }

    private func text(_ string: String, _ area: CGRect, _ size: CGFloat, _ color: UIColor,
                      bold: Bool = false, right: Bool = false) {
        let content = string.components(separatedBy: .newlines).joined(separator: " ") as NSString
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = right ? .right : .left
        paragraph.lineBreakMode = .byWordWrapping
        let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        var current = size
        while true {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: current, weight: bold ? .bold : .regular),
                .foregroundColor: color, .paragraphStyle: paragraph
            ]
            let need = content.boundingRect(with: CGSize(width: area.width, height: .greatestFiniteMagnitude),
                                            options: options, attributes: attributes, context: nil)
            if need.height <= area.height || current <= 6 {
                content.draw(with: area, options: options, attributes: attributes, context: nil)
                break
            }
            current -= 0.5
        }
    }

    private func begin(_ pdf: UIGraphicsPDFRendererContext, type: String) {
        pdf.beginPage()
        page += 1
        box(CGRect(x: 0, y: 0, width: 612, height: 87), ink)
        box(CGRect(x: 34, y: 19, width: 16, height: 4), amber)
        text(type, CGRect(x: 57, y: 15, width: 307, height: 14), 9.5, amber, bold: true)
        text(report.site.name, CGRect(x: 34, y: 32, width: 431, height: 30), 20, .white, bold: true)
        let client = report.site.client
        let subtitle = client.isEmpty ? report.scope : client + "     /     " + report.scope
        text(subtitle, CGRect(x: 34, y: 63, width: 430, height: 18), 10, .white)
        if let data = report.logo, let image = UIImage(data: data) {
            let area = CGRect(x: 478, y: 15, width: 100, height: 56)
            box(area, .white)
            ReportImage.draw(image, inside: area.insetBy(dx: 5, dy: 4))
        } else {
            text("PunchMark", CGRect(x: 475, y: 33, width: 103, height: 24), 17, .white, bold: true, right: true)
        }
        let counters = "\(active) ACTIVE      /      \(closed) CLOSED      /      \(late) OVERDUE"
        text(counters, CGRect(x: 34, y: 99, width: 320, height: 14), 9, gray, bold: true)
        let label = report.site.isDemo == true ? "DEMO · SAMPLE ILLUSTRATIONS" : "SITE INSPECTION"
        text(label, CGRect(x: 355, y: 99, width: 223, height: 14), 9, gray, bold: true, right: true)
        box(CGRect(x: 34, y: 120, width: 544, height: 1), fog)
        footer(pdf.cgContext)
    }

    private func footer(_ cg: CGContext) {
        box(CGRect(x: 34, y: 699, width: 544, height: 1), gray)
        let inspector = report.preparedBy ?? report.site.inspector
        if !inspector.clean.isEmpty {
            text("PREPARED BY", CGRect(x: 34, y: 709, width: 205, height: 14), 8, gray, bold: true)
            text(inspector, CGRect(x: 34, y: 724, width: 226, height: 25), 11, ink, bold: true)
        }
        if page == 1, !inspector.clean.isEmpty, !report.signature.isEmpty {
            let area = CGRect(x: 271, y: 706, width: 132, height: 44)
            cg.saveGState()
            cg.clip(to: area)
            cg.setLineWidth(1.15)
            cg.setStrokeColor(ink.cgColor)
            cg.setLineJoin(.round)
            cg.setLineCap(.round)
            for line in report.signature {
                cg.beginPath()
                for (i, point) in line.enumerated() {
                    let p = CGPoint(x: area.minX + point.x * area.width, y: area.minY + point.y * area.height)
                    if i == 0 { cg.move(to: p) } else { cg.addLine(to: p) }
                }
                cg.strokePath()
            }
            cg.restoreGState()
            text("INSPECTOR SIGNATURE", CGRect(x: 271, y: 755, width: 157, height: 12), 8, gray, bold: true)
        }
        text(prepared, CGRect(x: 34, y: 754, width: 220, height: 15), 9, gray)
        text("PAGE \(page)", CGRect(x: 426, y: 724, width: 152, height: 18), 11, ink, bold: true, right: true)
        text("Generated with PunchMark", CGRect(x: 426, y: 754, width: 152, height: 15), 9, gray, right: true)
    }

    private func summary(_ start: Int, _ pdf: UIGraphicsPDFRendererContext) {
        begin(pdf, type: "INSPECTION   /   SUMMARY")
        let end = min(start + 9, report.rows.count)
        text("Finding register", CGRect(x: 34, y: 138, width: 328, height: 32), 22, ink, bold: true)
        text("\(start + 1)–\(end) of \(report.rows.count)", CGRect(x: 370, y: 145, width: 208, height: 19),
             12, gray, right: true)
        box(CGRect(x: 34, y: 179, width: 544, height: 28), ink)
        for (x, title) in [(43, "ID"), (97, "FINDING   /   LOCATION"), (326, "ASSIGNEE   /   DUE"), (483, "STATUS")] {
            text(title, CGRect(x: CGFloat(x), y: 187, width: 200, height: 14), 8.5, .white, bold: true)
        }
        for i in start..<end {
            let row = report.rows[i]
            let y = CGFloat(207 + (i - start) * 53)
            if (i - start).isMultiple(of: 2) { box(CGRect(x: 34, y: y, width: 544, height: 53), fog) }
            text(row.label, CGRect(x: 43, y: y + 10, width: 49, height: 20), 10.5, ink, bold: true)
            text(row.title, CGRect(x: 97, y: y + 5, width: 218, height: 26), 10.5, ink, bold: true)
            text(row.location, CGRect(x: 97, y: y + 32, width: 218, height: 19), 9.5, gray)
            text(assignee(row), CGRect(x: 326, y: y + 6, width: 148, height: 25), 10.5, ink)
            text(due(row), CGRect(x: 326, y: y + 32, width: 148, height: 16), 9.5,
                 row.overdue(at: report.prepared) ? rust : gray)
            text(row.status.rawValue, CGRect(x: 483, y: y + 10, width: 90, height: 17),
                 10.5, row.status == .closed ? green : ink, bold: true)
            text(row.priority.rawValue, CGRect(x: 483, y: y + 32, width: 90, height: 16), 9.5, gray)
        }
    }

    private func assignee(_ row: Finding) -> String { row.assignee.isEmpty ? "Unassigned" : row.assignee }

    private func due(_ row: Finding) -> String {
        row.dueDate.map { "Due " + ReportDates.day($0) } ?? "No due date"
    }

    private func photos(_ keys: [UUID], x: CGFloat) {
        let columns = keys.count > 1 ? 2 : 1
        let count = max((keys.count + columns - 1) / columns, 1)
        let width = (264 - CGFloat(columns - 1) * 5) / CGFloat(columns)
        let height = (202 - CGFloat(count - 1) * 5) / CGFloat(count)
        if keys.isEmpty {
            box(CGRect(x: x, y: 270, width: 264, height: 202), fog)
            text("No photo attached", CGRect(x: x + 82, y: 361, width: 175, height: 17), 11, gray)
        }
        for (i, key) in keys.enumerated() {
            autoreleasepool {
                let left = x + CGFloat(i % columns) * (width + 5)
                let top = 270 + CGFloat(i / columns) * (height + 5)
                let area = CGRect(x: left, y: top, width: width, height: height)
                box(area, fog)
                let url = report.folder.appendingPathComponent(key.uuidString + ".jpg")
                if let image = ReportImage.photo(url, maxPixels: Int(max(width, height) * 3)) {
                    ReportImage.draw(image, inside: area)
                } else {
                    text("Photo unavailable", area.insetBy(dx: 8, dy: 14), 10, rust, bold: true)
                }
            }
        }
    }

    private func detail(_ row: Finding, _ pdf: UIGraphicsPDFRendererContext) {
        begin(pdf, type: "FINDING   /   " + row.label)
        let badge = CGRect(x: 463, y: 134, width: 115, height: 28)
        let done = row.status == .closed
        box(badge, done ? green : amber)
        text(row.status.rawValue.uppercased(), badge.insetBy(dx: 9, dy: 7),
             10, done ? .white : ink, bold: true)
        text(row.title, CGRect(x: 34, y: 132, width: 416, height: 46), 17, ink, bold: true)
        box(CGRect(x: 34, y: 183, width: 544, height: 51), fog)
        text("LOCATION", CGRect(x: 44, y: 189, width: 172, height: 13), 8, gray, bold: true)
        text(row.location, CGRect(x: 44, y: 203, width: 194, height: 28), 11, ink, bold: true)
        text("ASSIGNEE", CGRect(x: 250, y: 189, width: 154, height: 13), 8, gray, bold: true)
        text(assignee(row), CGRect(x: 250, y: 203, width: 164, height: 28), 11, ink, bold: true)
        text(row.priority.rawValue.uppercased() + " PRIORITY",
             CGRect(x: 428, y: 189, width: 144, height: 13), 8, gray, bold: true)
        text(due(row), CGRect(x: 428, y: 203, width: 144, height: 22),
             11, row.overdue(at: report.prepared) ? rust : ink, bold: true)
        let follow = done ? "AFTER · CLOSED" : "AFTER · UPDATED"
        let followDate = done ? row.lastTransition ?? row.updated : row.updated
        text("BEFORE   /   " + ReportDates.day(row.created),
             CGRect(x: 34, y: 246, width: 260, height: 18), 10, ink, bold: true)
        text(follow + "   /   " + ReportDates.day(followDate),
             CGRect(x: 314, y: 246, width: 264, height: 18), 10, ink, bold: true)
        photos(row.before, x: 34)
        photos(row.after, x: 314)
        var initial = ReportNote(row.notes.clean.isEmpty ? "No initial notes" : row.notes, ink: ink)
        var followUp = ReportNote(row.response.clean.isEmpty ? "No follow-up notes" : row.response, ink: ink)
        var y: CGFloat = 486
        while initial.remaining || followUp.remaining {
            let before = initial.position + followUp.position
            initial.printNext(CGRect(x: 34, y: y, width: 264, height: 686 - y), in: pdf.cgContext)
            followUp.printNext(CGRect(x: 314, y: y, width: 264, height: 686 - y), in: pdf.cgContext)
            guard initial.remaining || followUp.remaining else { break }
            guard initial.position + followUp.position > before else {
                // Never emit a seemingly valid report with incomplete notes.
                invalidLayout = true
                return
            }
            begin(pdf, type: "FINDING   /   " + row.label + "   /   CONTINUED")
            text(row.title, CGRect(x: 34, y: 136, width: 544, height: 44), 17, ink, bold: true)
            text("BEFORE   /   INITIAL NOTES", CGRect(x: 34, y: 186, width: 264, height: 18), 10, gray, bold: true)
            text("AFTER   /   FOLLOW-UP", CGRect(x: 314, y: 186, width: 264, height: 18), 10, gray, bold: true)
            y = 211
        }
    }

    private(set) var invalidLayout = false
}
