import Foundation

/// Fixed register layout. Inline strings keep spreadsheet formulas inert.
enum WorkbookXML {
    static let sheetNS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    static let relNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    static let packageNS = "http://schemas.openxmlformats.org/package/2006/relationships"

    static func escape(_ string: String) -> String {
        var safe = ""
        for scalar in string.unicodeScalars {
            switch scalar.value {
            case 9, 10, 13, 32...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF:
                safe.unicodeScalars.append(scalar)
            default: continue
            }
        }
        if safe.contains("_") {
            safe = safe.replacingOccurrences(of: "_(?=[xX][0-9a-fA-F]{4}_)", with: "_x005F_", options: .regularExpression)
        }
        return safe.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    static func text(_ address: String, _ value: String, _ style: Int) -> String {
        "<c r=\"\(address)\" s=\"\(style)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escape(value))</t></is></c>"
    }

    static func value(_ address: String, _ number: String, _ style: Int) -> String {
        "<c r=\"\(address)\" s=\"\(style)\"><v>\(number)</v></c>"
    }

    static func relationships(_ links: [(String, String)]) -> String {
        var xml = "<Relationships xmlns=\"\(packageNS)\">"
        for (index, rel) in links.enumerated() {
            xml += relationship(index + 1, kind: rel.0, target: rel.1)
        }
        return xml + "</Relationships>"
    }

    static func relationship(_ index: Int, kind: String, target: String) -> String {
        "<Relationship Id=\"rId\(index)\" Type=\"\(relNS)/\(kind)\" Target=\"\(target)\"/>"
    }

    static func types(withDrawing: Bool) -> String {
        let drawing = withDrawing ? #"<Override PartName="/xl/drawings/drawing1.xml" ContentType="application/vnd.openxmlformats-officedocument.drawing+xml"/>"# : ""
        return """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>
        <Default Extension="jpeg" ContentType="image/jpeg"/>
        <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
        <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
        <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
        <Override PartName="/xl/worksheets/sheet2.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
        \(drawing)</Types>
        """
    }

    static let workbook = """
    <workbook xmlns="\(sheetNS)" xmlns:r="\(relNS)">
    <bookViews><workbookView activeTab="0"/></bookViews>
    <sheets><sheet name="Register" sheetId="1" r:id="rId1"/><sheet name="Evidence" sheetId="2" r:id="rId2"/></sheets>
    <definedNames>
    <definedName name="_xlnm.Print_Titles" localSheetId="0">'Register'!$1:$4</definedName>
    <definedName name="_xlnm.Print_Titles" localSheetId="1">'Evidence'!$1:$4</definedName>
    </definedNames></workbook>
    """

    // Styles 0–4 default/title/context/summary/header. 5–8 text, alternate,
    // date and timestamp. 9–12 status chips and ID. 13–14 warning and count.
    static let styles = """
    <styleSheet xmlns="\(sheetNS)">
    <numFmts count="2"><numFmt numFmtId="164" formatCode="yyyy-mm-dd"/>
    <numFmt numFmtId="165" formatCode="yyyy-mm-dd hh:mm"/></numFmts>
    <fonts count="7">
    <font><sz val="11"/><color rgb="FF142938"/><name val="Calibri"/></font>
    <font><b/><sz val="17"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font>
    <font><b/><sz val="11"/><color rgb="FFFFBA33"/><name val="Calibri"/></font>
    <font><b/><sz val="11"/><color rgb="FF142938"/><name val="Calibri"/></font>
    <font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font>
    <font><b/><sz val="11"/><color rgb="FF126453"/><name val="Calibri"/></font>
    <font><b/><sz val="11"/><color rgb="FF8F381F"/><name val="Calibri"/></font>
    </fonts>
    <fills count="9">
    <fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FF142938"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FFFFBA33"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FF315365"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FFF2F6F7"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FFDBF0E9"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FFFFEAD0"/></patternFill></fill>
    <fill><patternFill patternType="solid"><fgColor rgb="FFE5EFF8"/></patternFill></fill>
    </fills>
    <borders count="2"><border><left/><right/><top/><bottom/><diagonal/></border>
    <border><left/><right/><top/><bottom style="thin"><color rgb="FFD7E1E4"/></bottom><diagonal/></border></borders>
    <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
    <cellXfs count="15">
    <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
    <xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyAlignment="1"><alignment vertical="center" indent="1"/></xf>
    <xf numFmtId="0" fontId="2" fillId="2" borderId="0" xfId="0" applyAlignment="1"><alignment vertical="center" indent="1" wrapText="1"/></xf>
    <xf numFmtId="0" fontId="3" fillId="3" borderId="0" xfId="0" applyAlignment="1"><alignment vertical="center" indent="1" wrapText="1"/></xf>
    <xf numFmtId="0" fontId="4" fillId="4" borderId="0" xfId="0" applyAlignment="1"><alignment vertical="center" indent="1" wrapText="1"/></xf>
    <xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyAlignment="1"><alignment vertical="center" indent="1" wrapText="1"/></xf>
    <xf numFmtId="0" fontId="0" fillId="5" borderId="1" xfId="0" applyAlignment="1"><alignment vertical="center" indent="1" wrapText="1"/></xf>
    <xf numFmtId="164" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyAlignment="1"><alignment vertical="center" horizontal="center"/></xf>
    <xf numFmtId="165" fontId="0" fillId="0" borderId="1" xfId="0" applyNumberFormat="1" applyAlignment="1"><alignment vertical="center" horizontal="center"/></xf>
    <xf numFmtId="0" fontId="5" fillId="6" borderId="1" xfId="0" applyAlignment="1"><alignment vertical="center" horizontal="center"/></xf>
    <xf numFmtId="0" fontId="6" fillId="7" borderId="1" xfId="0" applyAlignment="1"><alignment vertical="center" horizontal="center"/></xf>
    <xf numFmtId="0" fontId="3" fillId="8" borderId="1" xfId="0" applyAlignment="1"><alignment vertical="center" horizontal="center"/></xf>
    <xf numFmtId="0" fontId="3" fillId="5" borderId="1" xfId="0" applyAlignment="1"><alignment vertical="center" horizontal="center"/></xf>
    <xf numFmtId="0" fontId="6" fillId="7" borderId="1" xfId="0" applyAlignment="1"><alignment vertical="center" horizontal="center" wrapText="1"/></xf>
    <xf numFmtId="0" fontId="0" fillId="0" borderId="1" xfId="0" applyAlignment="1"><alignment vertical="center" horizontal="center"/></xf>
    </cellXfs>
    <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
    </styleSheet>
    """

    static func sheet(caption: String, context: String, summary: String, headers: [String],
                      widths: [Int], lastRow: Int, data: String, hasPictures: Bool = false) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        let last = letters[headers.count - 1]
        var cols = "", header = ""
        for (index, width) in widths.enumerated() {
            cols += "<col min=\"\(index + 1)\" max=\"\(index + 1)\" width=\"\(width)\" customWidth=\"1\"/>"
            header += text("\(letters[index])4", headers[index], 4)
        }
        let filter = lastRow > 4 ? "<autoFilter ref=\"A4:\(last)\(lastRow)\"/>" : ""
        let drawing = hasPictures ? #"<drawing r:id="rId1"/>"# : ""
        return """
        <worksheet xmlns="\(sheetNS)" xmlns:r="\(relNS)">
        <sheetPr><pageSetUpPr fitToPage="1"/></sheetPr>
        <dimension ref="A1:\(last)\(lastRow)"/>
        <sheetViews><sheetView showGridLines="0" zoomScale="85" workbookViewId="0">
        <pane xSplit="1" ySplit="4" topLeftCell="B5" activePane="bottomRight" state="frozen"/>
        <selection pane="bottomRight" activeCell="B5" sqref="B5"/>
        </sheetView></sheetViews>
        <sheetFormatPr defaultRowHeight="16"/>
        <cols>\(cols)</cols><sheetData>
        <row r="1" ht="37" customHeight="1">\(text("A1", caption, 1))</row>
        <row r="2" ht="31" customHeight="1">\(text("A2", context, 2))</row>
        <row r="3" ht="27" customHeight="1">\(text("A3", summary, 3))</row>
        <row r="4" ht="32" customHeight="1">\(header)</row>
        \(data)</sheetData>\(filter)
        <mergeCells count="3"><mergeCell ref="A1:\(last)1"/><mergeCell ref="A2:\(last)2"/><mergeCell ref="A3:\(last)3"/></mergeCells>
        <pageMargins left="0.28" right="0.28" top="0.42" bottom="0.45" header="0.18" footer="0.2"/>
        <pageSetup paperSize="8" orientation="landscape" fitToWidth="1" fitToHeight="0"/>
        <headerFooter><oddFooter>&amp;LPunchMark   /   &amp;A&amp;R&amp;P / &amp;N</oddFooter></headerFooter>
        \(drawing)</worksheet>
        """
    }
}
