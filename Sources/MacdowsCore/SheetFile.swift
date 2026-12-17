import Foundation

/// A simple sheet: the cells as they were typed, a formula starting with "=". Reads and writes .xlsx (the
/// first sheet's values and formulas, no formatting) and CSV. Enough to fix a number or add a row, not Excel.
public struct Sheet: Equatable {
    public var rows: [[String]]
    /// The result Excel last stored for each formula cell, for when ours cannot work one out.
    public var cached: [String: String] = [:]

    public init(rows: [[String]] = [], cached: [String: String] = [:]) {
        self.rows = rows
        self.cached = cached
    }

    public var columnCount: Int { rows.map(\.count).max() ?? 0 }

    public func text(_ row: Int, _ column: Int) -> String {
        rows.indices.contains(row) && rows[row].indices.contains(column) ? rows[row][column] : ""
    }

    public mutating func set(_ text: String, row: Int, column: Int) {
        while rows.count <= row { rows.append([]) }
        while rows[row].count <= column { rows[row].append("") }
        rows[row][column] = text
        cached["\(row),\(column)"] = nil
    }

    /// What the cell shows: a formula's result, or the text itself.
    public func shown(_ row: Int, _ column: Int) -> String {
        let value = text(row, column)
        guard value.hasPrefix("=") else { return value }
        return SheetFormula.evaluate(self, row: row, column: column) ?? cached["\(row),\(column)"] ?? "#?"
    }

    public static func columnName(_ index: Int) -> String {
        var name = "", number = index
        repeat {
            name = String(UnicodeScalar(UInt8(65 + number % 26))) + name
            number = number / 26 - 1
        } while number >= 0
        return name
    }

    public static func columnIndex(_ letters: String) -> Int? {
        guard !letters.isEmpty else { return nil }
        var value = 0
        for scalar in letters.uppercased().unicodeScalars {
            guard scalar.value >= 65, scalar.value <= 90 else { return nil }
            value = value * 26 + Int(scalar.value) - 64
        }
        return value - 1
    }
}

public enum SheetFile {
    public enum Failure: Error { case unreadable, cannotWrite }

    // MARK: Reading

    public static func read(_ url: URL) throws -> Sheet {
        let names = try unzipList(url)
        let sheetPath = names.contains("xl/worksheets/sheet1.xml") ? "xl/worksheets/sheet1.xml" : names.filter { $0.hasPrefix("xl/worksheets/") && $0.hasSuffix(".xml") }.sorted().first
        guard let sheetPath, let sheetData = try unzipPart(url, sheetPath) else { throw Failure.unreadable }
        var strings: [String] = []
        if names.contains("xl/sharedStrings.xml"), let data = try unzipPart(url, "xl/sharedStrings.xml") {
            let parser = StringsParser()
            parser.run(data)
            strings = parser.strings
        }
        let parser = SheetParser(strings: strings)
        parser.run(sheetData)
        return parser.sheet
    }

    private static func unzipList(_ url: URL) throws -> [String] {
        guard let output = try run("/usr/bin/unzip", ["-Z1", url.path]), let text = String(data: output, encoding: .utf8) else { throw Failure.unreadable }
        return text.split(separator: "\n").map(String.init)
    }

    private static func unzipPart(_ url: URL, _ path: String) throws -> Data? {
        try run("/usr/bin/unzip", ["-p", url.path, path])
    }

    private static func run(_ tool: String, _ arguments: [String]) throws -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }

    private final class StringsParser: NSObject, XMLParserDelegate {
        var strings: [String] = []
        private var current = ""
        private var inText = false
        func run(_ data: Data) {
            let parser = XMLParser(data: data)
            parser.delegate = self
            parser.parse()
        }
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            if name == "si" { current = "" }
            if name == "t" { inText = true }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { if inText { current += string } }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "t" { inText = false }
            if name == "si" { strings.append(current) }
        }
    }

    private final class SheetParser: NSObject, XMLParserDelegate {
        private let strings: [String]
        private(set) var sheet = Sheet()
        private var row = 0, column = 0
        private var kind = ""
        private var value = "", formula = "", inline = ""
        private var capture: String?
        init(strings: [String]) { self.strings = strings }
        func run(_ data: Data) {
            let parser = XMLParser(data: data)
            parser.delegate = self
            parser.parse()
        }
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
            switch name {
            case "c":
                kind = attributes["t"] ?? ""
                value = ""; formula = ""; inline = ""
                if let reference = attributes["r"], let (r, c) = SheetFormula.parse(reference: reference) { row = r; column = c }
            case "v", "f", "t": capture = name
            default: break
            }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) {
            switch capture {
            case "v": value += string
            case "f": formula += string
            case "t": inline += string
            default: break
            }
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if ["v", "f", "t"].contains(name) { capture = nil }
            guard name == "c" else { return }
            var shown = value
            if kind == "s", let index = Int(value), strings.indices.contains(index) { shown = strings[index] }
            if kind == "inlineStr" { shown = inline }
            if kind == "b" { shown = value == "1" ? "TRUE" : "FALSE" }
            if !formula.isEmpty {
                sheet.set("=" + formula, row: row, column: column)
                sheet.cached["\(row),\(column)"] = shown
            } else if !shown.isEmpty {
                sheet.set(shown, row: row, column: column)
            }
        }
    }

    // MARK: Writing

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    public static func writeXlsx(_ sheet: Sheet, to output: URL) throws {
        let files = FileManager.default
        let work = files.temporaryDirectory.appendingPathComponent("xlsx-\(UUID().uuidString)")
        defer { try? files.removeItem(at: work) }
        var body = ""
        for (r, cells) in sheet.rows.enumerated() where cells.contains(where: { !$0.isEmpty }) {
            body += "<row r=\"\(r + 1)\">"
            for (c, text) in cells.enumerated() where !text.isEmpty {
                let reference = Sheet.columnName(c) + String(r + 1)
                if text.hasPrefix("=") {
                    let result = sheet.shown(r, c)
                    let type = Double(result) == nil ? " t=\"str\"" : ""
                    body += "<c r=\"\(reference)\"\(type)><f>\(escape(String(text.dropFirst())))</f><v>\(escape(result == "#?" ? "" : result))</v></c>"
                } else if Double(text)?.isFinite == true, !text.hasPrefix("+"), !text.hasPrefix("0") || text == "0" || text.hasPrefix("0.") {
                    body += "<c r=\"\(reference)\"><v>\(text)</v></c>"
                } else {
                    body += "<c r=\"\(reference)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escape(text))</t></is></c>"
                }
            }
            body += "</row>"
        }
        let header = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        let parts: [String: String] = [
            "[Content_Types].xml": header + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Default Extension=\"xml\" ContentType=\"application/xml\"/><Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/><Override PartName=\"/xl/worksheets/sheet1.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/></Types>",
            "_rels/.rels": header + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>",
            "xl/workbook.xml": header + "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\"><sheets><sheet name=\"Sheet1\" sheetId=\"1\" r:id=\"rId1\"/></sheets><calcPr fullCalcOnLoad=\"1\"/></workbook>",
            "xl/_rels/workbook.xml.rels": header + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet1.xml\"/></Relationships>",
            "xl/worksheets/sheet1.xml": header + "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>\(body)</sheetData></worksheet>",
        ]
        for (path, text) in parts {
            let file = work.appendingPathComponent(path)
            try files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        let packed = work.appendingPathExtension("zip")
        defer { try? files.removeItem(at: packed) }
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = work
        zip.arguments = ["-q", "-X", "-r", packed.path, "[Content_Types].xml", "_rels", "xl"]
        try zip.run()
        zip.waitUntilExit()
        guard zip.terminationStatus == 0 else { throw Failure.cannotWrite }
        if files.fileExists(atPath: output.path) { try files.removeItem(at: output) }
        try files.moveItem(at: packed, to: output)
    }

    // MARK: CSV

    public static func csv(_ sheet: Sheet, separator: Character = ",") -> String {
        var lines: [String] = []
        for r in sheet.rows.indices {
            let cells = (0..<sheet.rows[r].count).map { c -> String in
                let text = sheet.rows[r][c]
                return text.contains(separator) || text.contains("\"") || text.contains("\n") ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
            }
            lines.append(cells.joined(separator: String(separator)))
        }
        while lines.last == "" { lines.removeLast() }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// A formula such as =SUM(A1:A3)*2: numbers, cells, ranges, + - * / ^ and parentheses, and the functions
/// SUM, AVERAGE, MIN, MAX, COUNT and ABS.
public enum SheetFormula {
    public static func parse(reference: String) -> (row: Int, column: Int)? {
        let letters = reference.filter { $0.isLetter && $0 != "$" }
        let digits = reference.filter(\.isNumber)
        guard let column = Sheet.columnIndex(letters), let row = Int(digits), row > 0 else { return nil }
        return (row - 1, column)
    }

    private struct Failure: Error {}

    public static func evaluate(_ sheet: Sheet, row: Int, column: Int) -> String? {
        var parser = Parser(sheet: sheet, text: String(sheet.text(row, column).dropFirst()), visiting: ["\(row),\(column)"])
        guard let value = try? parser.expression(), parser.atEnd else { return nil }
        return format(value)
    }

    public static func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(Int(value)) }
        return String(format: "%.10g", value)
    }

    private struct Parser {
        let sheet: Sheet
        let chars: [Character]
        var position = 0
        var visiting: Set<String>

        init(sheet: Sheet, text: String, visiting: Set<String>) {
            self.sheet = sheet
            chars = Array(text.replacingOccurrences(of: " ", with: ""))
            self.visiting = visiting
        }

        var atEnd: Bool { position >= chars.count }
        private var next: Character? { position < chars.count ? chars[position] : nil }

        mutating func expression() throws -> Double {
            var value = try term()
            while let c = next, c == "+" || c == "-" {
                position += 1
                let right = try term()
                value = c == "+" ? value + right : value - right
            }
            return value
        }

        private mutating func term() throws -> Double {
            var value = try power()
            while let c = next, c == "*" || c == "/" {
                position += 1
                let right = try power()
                if c == "/", right == 0 { throw Failure() }
                value = c == "*" ? value * right : value / right
            }
            return value
        }

        private mutating func power() throws -> Double {
            let base = try unary()
            if next == "^" {
                position += 1
                return pow(base, try power())
            }
            return base
        }

        private mutating func unary() throws -> Double {
            if next == "-" { position += 1; return -(try unary()) }
            if next == "+" { position += 1; return try unary() }
            return try primary()
        }

        private mutating func primary() throws -> Double {
            guard let c = next else { throw Failure() }
            if c == "(" {
                position += 1
                let value = try expression()
                guard next == ")" else { throw Failure() }
                position += 1
                return value
            }
            if c.isNumber || c == "." {
                let start = position
                while let d = next, d.isNumber || d == "." { position += 1 }
                guard let value = Double(String(chars[start..<position])) else { throw Failure() }
                return value
            }
            guard c.isLetter || c == "$" else { throw Failure() }
            let start = position
            while let d = next, d.isLetter || d.isNumber || d == "$" { position += 1 }
            let word = String(chars[start..<position])
            if next == "(" {
                position += 1
                var values: [Double] = []
                while next != ")" {
                    values += try argument()
                    if next == "," || next == ";" { position += 1 } else if next != ")" { throw Failure() }
                }
                position += 1
                return try apply(word.uppercased(), values)
            }
            if next == ":" {
                position += 1
                let second = position
                while let d = next, d.isLetter || d.isNumber || d == "$" { position += 1 }
                return try rangeValues(word, String(chars[second..<position])).first ?? 0
            }
            return try cell(word)
        }

        private mutating func argument() throws -> [Double] {
            let start = position
            // A range such as A1:B3 gives all its cells.
            var look = position
            while look < chars.count, chars[look].isLetter || chars[look].isNumber || chars[look] == "$" { look += 1 }
            if look < chars.count, chars[look] == ":", look > start {
                let first = String(chars[start..<look])
                var end = look + 1
                while end < chars.count, chars[end].isLetter || chars[end].isNumber || chars[end] == "$" { end += 1 }
                let second = String(chars[(look + 1)..<end])
                position = end
                return try rangeValues(first, second)
            }
            return [try expression()]
        }

        private func rangeValues(_ first: String, _ second: String) throws -> [Double] {
            guard let a = SheetFormula.parse(reference: first), let b = SheetFormula.parse(reference: second) else { throw Failure() }
            var values: [Double] = []
            for r in min(a.row, b.row)...max(a.row, b.row) {
                for c in min(a.column, b.column)...max(a.column, b.column) {
                    if let value = try? numeric(r, c) { values.append(value) }
                }
            }
            return values
        }

        private func cell(_ reference: String) throws -> Double {
            guard let spot = SheetFormula.parse(reference: reference) else { throw Failure() }
            return try numeric(spot.row, spot.column)
        }

        private func numeric(_ row: Int, _ column: Int) throws -> Double {
            let text = sheet.text(row, column)
            if text.hasPrefix("=") {
                let key = "\(row),\(column)"
                guard !visiting.contains(key), visiting.count < 60 else { throw Failure() }
                var inner = Parser(sheet: sheet, text: String(text.dropFirst()), visiting: visiting.union([key]))
                let value = try inner.expression()
                guard inner.atEnd else { throw Failure() }
                return value
            }
            if text.isEmpty { return 0 }
            guard let value = Double(text.replacingOccurrences(of: ",", with: ".")) else { throw Failure() }
            return value
        }

        private func apply(_ name: String, _ values: [Double]) throws -> Double {
            switch name {
            case "SUM": return values.reduce(0, +)
            case "AVERAGE": guard !values.isEmpty else { throw Failure() }; return values.reduce(0, +) / Double(values.count)
            case "MIN": guard let v = values.min() else { throw Failure() }; return v
            case "MAX": guard let v = values.max() else { throw Failure() }; return v
            case "COUNT": return Double(values.count)
            case "ABS": guard let v = values.first else { throw Failure() }; return abs(v)
            default: throw Failure()
            }
        }
    }
}
