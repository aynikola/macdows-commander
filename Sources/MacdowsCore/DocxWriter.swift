import Foundation

/// A document as a list of blocks, the shape the Write editor reports it in for Word export.
public struct DocxBlock: Codable, Equatable {
    public struct Run: Codable, Equatable {
        public var text: String?
        public var bold: Bool?
        public var italic: Bool?
        public var underline: Bool?
        public var code: Bool?
        public var link: String?
        /// RRGGBB
        public var color: String?
        /// A picture's address, in place of text.
        public var image: String?
        public var width: Double?
        public var height: Double?

        public init(text: String, bold: Bool? = nil, italic: Bool? = nil, link: String? = nil) {
            self.text = text
            self.bold = bold
            self.italic = italic
            self.link = link
        }
    }

    /// p, h1…h6, bullet, number, quote, code, rule or table.
    public var type: String
    public var runs: [Run]?
    public var level: Int?
    /// Background color as RRGGBB, for boxes and header boxes.
    public var fill: String?
    /// For tables: rows of cells of blocks.
    public var rows: [[[DocxBlock]]]?

    public init(type: String, runs: [Run]? = nil, level: Int? = nil, fill: String? = nil, rows: [[[DocxBlock]]]? = nil) {
        self.type = type
        self.runs = runs
        self.level = level
        self.fill = fill
        self.rows = rows
    }
}

public enum DocxWriter {
    public enum Failure: Error { case cannotPack }

    /// `picture` gives the bytes of an image address and its size in points, or nil to leave it out.
    public static func write(_ blocks: [DocxBlock], to output: URL, picture: @escaping (String) -> (data: Data, width: Double, height: Double)?) throws {
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent("docx-\(UUID().uuidString)")
        defer { try? files.removeItem(at: work) }
        var builder = Builder(picture: picture)
        let body = blocks.map { builder.block($0) }.joined()
        var parts: [String: Data] = [:]
        func part(_ path: String, _ text: String) { parts[path] = Data(("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n" + text).utf8) }

        part("[Content_Types].xml", """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Default Extension="png" ContentType="image/png"/><Default Extension="jpg" ContentType="image/jpeg"/><Default Extension="gif" ContentType="image/gif"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/><Override PartName="/word/numbering.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.numbering+xml"/></Types>
        """)
        part("_rels/.rels", """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>
        """)
        part("word/_rels/document.xml.rels", """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/numbering" Target="numbering.xml"/>\(builder.relationships.joined())</Relationships>
        """)
        part("word/document.xml", """
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture"><w:body>\(body)<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134"/></w:sectPr></w:body></w:document>
        """)
        let headings = zip(1...6, [48, 36, 28, 26, 24, 22]).map { level, size in
            "<w:style w:type=\"paragraph\" w:styleId=\"Heading\(level)\"><w:name w:val=\"heading \(level)\"/><w:basedOn w:val=\"Normal\"/><w:next w:val=\"Normal\"/><w:qFormat/><w:pPr><w:keepNext/><w:spacing w:before=\"240\" w:after=\"120\"/><w:outlineLvl w:val=\"\(level - 1)\"/></w:pPr><w:rPr><w:b/><w:sz w:val=\"\(size)\"/></w:rPr></w:style>"
        }.joined()
        part("word/styles.xml", """
        <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:docDefaults><w:rPrDefault><w:rPr><w:rFonts w:ascii="Georgia" w:hAnsi="Georgia" w:cs="Georgia"/><w:sz w:val="22"/></w:rPr></w:rPrDefault><w:pPrDefault><w:pPr><w:spacing w:after="140" w:line="288" w:lineRule="auto"/></w:pPr></w:pPrDefault></w:docDefaults><w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>\(headings)<w:style w:type="paragraph" w:styleId="Quote"><w:name w:val="Quote"/><w:basedOn w:val="Normal"/><w:pPr><w:pBdr><w:left w:val="single" w:sz="24" w:space="12" w:color="D4A574"/></w:pBdr><w:ind w:left="480"/></w:pPr><w:rPr><w:i/></w:rPr></w:style></w:styles>
        """)
        let levels = { (format: String, text: (Int) -> String) in
            (0...8).map { "<w:lvl w:ilvl=\"\($0)\"><w:start w:val=\"1\"/><w:numFmt w:val=\"\(format)\"/><w:lvlText w:val=\"\(text($0))\"/><w:pPr><w:ind w:left=\"\(720 * ($0 + 1))\" w:hanging=\"360\"/></w:pPr></w:lvl>" }.joined()
        }
        // Each numbered list gets its own instance, so its numbers start from one again.
        let instances = (0..<builder.numberedLists).map {
            "<w:num w:numId=\"\($0 + 2)\"><w:abstractNumId w:val=\"1\"/><w:lvlOverride w:ilvl=\"0\"><w:startOverride w:val=\"1\"/></w:lvlOverride></w:num>"
        }.joined()
        part("word/numbering.xml", """
        <w:numbering xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:abstractNum w:abstractNumId="0">\(levels("bullet") { _ in "•" })</w:abstractNum><w:abstractNum w:abstractNumId="1">\(levels("decimal") { "%\($0 + 1)." })</w:abstractNum><w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>\(instances)</w:numbering>
        """)
        for (name, data) in builder.media { parts["word/media/\(name)"] = data }

        for (path, data) in parts {
            let file = work.appendingPathComponent(path)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        let packed = work.appendingPathExtension("zip")
        defer { try? files.removeItem(at: packed) }
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = work
        zip.arguments = ["-q", "-X", "-r", packed.path, "."]
        try zip.run()
        zip.waitUntilExit()
        guard zip.terminationStatus == 0 else { throw Failure.cannotPack }
        try Data(contentsOf: packed).write(to: output, options: .atomic)
    }

    static func escape(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "\t", "\n": result.unicodeScalars.append(scalar)
            default:
                // XML can't hold the other control characters at all.
                if scalar.value >= 0x20, scalar.value != 0xFFFE, scalar.value != 0xFFFF { result.unicodeScalars.append(scalar) }
            }
        }
        return result
    }

    private struct Builder {
        let picture: (String) -> (data: Data, width: Double, height: Double)?
        var relationships: [String] = []
        var media: [(String, Data)] = []
        var numberedLists = 0
        private var inNumberedList = false
        private var nextRelationship = 3

        init(picture: @escaping (String) -> (data: Data, width: Double, height: Double)?) { self.picture = picture }

        mutating func block(_ block: DocxBlock) -> String {
            if block.type != "number" { inNumberedList = false }
            if block.type == "table" { return table(block.rows ?? []) }
            var properties = ""
            switch block.type {
            case "h1", "h2", "h3", "h4", "h5", "h6": properties += "<w:pStyle w:val=\"Heading\(block.type.dropFirst())\"/>"
            case "quote": properties += "<w:pStyle w:val=\"Quote\"/>"
            case "bullet": properties += "<w:numPr><w:ilvl w:val=\"\(min(8, block.level ?? 0))\"/><w:numId w:val=\"1\"/></w:numPr>"
            case "number":
                if !inNumberedList { numberedLists += 1; inNumberedList = true }
                properties += "<w:numPr><w:ilvl w:val=\"\(min(8, block.level ?? 0))\"/><w:numId w:val=\"\(numberedLists + 1)\"/></w:numPr>"
            case "rule": properties += "<w:pBdr><w:bottom w:val=\"single\" w:sz=\"6\" w:space=\"1\" w:color=\"BBBBBB\"/></w:pBdr>"
            default: break
            }
            let fill = block.fill ?? (block.type == "code" ? "F2F2F2" : nil)
            if let fill { properties += "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"\(DocxWriter.escape(fill))\"/>" }
            let content = (block.runs ?? []).map { run($0, code: block.type == "code") }.joined()
            return "<w:p><w:pPr>\(properties)</w:pPr>\(content)</w:p>"
        }

        private mutating func table(_ rows: [[[DocxBlock]]]) -> String {
            let columns = rows.map(\.count).max() ?? 0
            guard columns > 0 else { return "" }
            let width = 9638 / columns
            let border = ["top", "left", "bottom", "right", "insideH", "insideV"].map { "<w:\($0) w:val=\"single\" w:sz=\"4\" w:space=\"0\" w:color=\"BBBBBB\"/>" }.joined()
            var xml = "<w:tbl><w:tblPr><w:tblW w:w=\"5000\" w:type=\"pct\"/><w:tblBorders>\(border)</w:tblBorders></w:tblPr><w:tblGrid>"
            xml += String(repeating: "<w:gridCol w:w=\"\(width)\"/>", count: columns) + "</w:tblGrid>"
            for row in rows {
                xml += "<w:tr>"
                for column in 0..<columns {
                    let cell = column < row.count ? row[column] : []
                    let content = cell.map { block($0) }.joined()
                    // Word refuses a cell without a paragraph at its end.
                    xml += "<w:tc><w:tcPr><w:tcW w:w=\"\(width)\" w:type=\"dxa\"/></w:tcPr>\(content.hasSuffix("</w:p>") ? content : content + "<w:p/>")</w:tc>"
                }
                xml += "</w:tr>"
            }
            return xml + "</w:tbl><w:p/>"
        }

        private mutating func relationship(_ type: String, target: String, external: Bool = false) -> String {
            let id = "rId\(nextRelationship)"
            nextRelationship += 1
            relationships.append("<Relationship Id=\"\(id)\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/\(type)\" Target=\"\(DocxWriter.escape(target))\"\(external ? " TargetMode=\"External\"" : "")/>")
            return id
        }

        private mutating func run(_ run: DocxBlock.Run, code: Bool) -> String {
            if let address = run.image { return image(address, run: run) }
            var properties = ""
            if run.code == true || code { properties += "<w:rFonts w:ascii=\"Menlo\" w:hAnsi=\"Menlo\" w:cs=\"Menlo\"/>" }
            if run.bold == true { properties += "<w:b/>" }
            if run.italic == true { properties += "<w:i/>" }
            if run.link != nil { properties += "<w:color w:val=\"0563C1\"/>" } else if let color = run.color { properties += "<w:color w:val=\"\(DocxWriter.escape(color))\"/>" }
            if run.underline == true || run.link != nil { properties += "<w:u w:val=\"single\"/>" }
            let lines = (run.text ?? "").split(separator: "\n", omittingEmptySubsequences: false)
            let text = lines.map { "<w:t xml:space=\"preserve\">\(DocxWriter.escape(String($0)))</w:t>" }.joined(separator: "<w:br/>")
            let xml = "<w:r><w:rPr>\(properties)</w:rPr>\(text)</w:r>"
            guard let link = run.link else { return xml }
            return "<w:hyperlink r:id=\"\(relationship("hyperlink", target: link, external: true))\">\(xml)</w:hyperlink>"
        }

        private mutating func image(_ address: String, run: DocxBlock.Run) -> String {
            guard let found = picture(address) else { return "" }
            let kind = found.data.starts(with: [0x89, 0x50]) ? "png" : found.data.starts(with: [0x47, 0x49]) ? "gif" : "jpg"
            let number = media.count + 1
            let name = "image\(number).\(kind)"
            media.append((name, found.data))
            let id = relationship("image", target: "media/\(name)")
            var width = run.width ?? found.width, height = run.height ?? found.height
            // No wider than the text of an A4 page.
            if width > 480 {
                height *= 480 / width
                width = 480
            }
            let cx = Int(max(1, width) * 12700), cy = Int(max(1, height) * 12700)
            return "<w:r><w:drawing><wp:inline><wp:extent cx=\"\(cx)\" cy=\"\(cy)\"/><wp:docPr id=\"\(number)\" name=\"\(name)\"/><a:graphic><a:graphicData uri=\"http://schemas.openxmlformats.org/drawingml/2006/picture\"><pic:pic><pic:nvPicPr><pic:cNvPr id=\"\(number)\" name=\"\(name)\"/><pic:cNvPicPr/></pic:nvPicPr><pic:blipFill><a:blip r:embed=\"\(id)\"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x=\"0\" y=\"0\"/><a:ext cx=\"\(cx)\" cy=\"\(cy)\"/></a:xfrm><a:prstGeom prst=\"rect\"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>"
        }
    }
}
