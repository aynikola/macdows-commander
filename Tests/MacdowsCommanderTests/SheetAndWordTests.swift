import AppKit
import XCTest
import MacdowsCore
@testable import MacdowsCommander

final class SheetAndWordTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("sheet-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func testFormulasAreWorkedOut() {
        var sheet = Sheet(rows: [["10", "20", "x"], ["=A1+B1*2", "=SUM(A1:B1)", "=AVERAGE(A1:B1)"], ["=A2/0", "=(A1+B1)/3", "=C1+1"]])
        XCTAssertEqual(sheet.shown(1, 0), "50")
        XCTAssertEqual(sheet.shown(1, 1), "30")
        XCTAssertEqual(sheet.shown(1, 2), "15")
        XCTAssertEqual(sheet.shown(2, 0), "#?")
        XCTAssertEqual(sheet.shown(2, 1), "10")
        XCTAssertEqual(sheet.shown(2, 2), "#?")
        sheet.set("=A4", row: 3, column: 0)
        XCTAssertEqual(sheet.shown(3, 0), "#?")
        XCTAssertEqual(Sheet.columnName(0), "A")
        XCTAssertEqual(Sheet.columnName(26), "AA")
        XCTAssertEqual(Sheet.columnIndex("AB"), 27)
    }

    func testSheetSurvivesSavingAsXlsx() throws {
        var sheet = Sheet(rows: [["Ad", "Tutar"], ["Çay & <kahve>", "12.5"], ["Toplam", "=SUM(B2:B2)"], ["007", ""]])
        sheet.set("son", row: 5, column: 3)
        let url = folder.appendingPathComponent("a.xlsx")
        try SheetFile.writeXlsx(sheet, to: url)
        let back = try SheetFile.read(url)
        XCTAssertEqual(back.text(1, 0), "Çay & <kahve>")
        XCTAssertEqual(back.text(1, 1), "12.5")
        XCTAssertEqual(back.text(2, 1), "=SUM(B2:B2)")
        XCTAssertEqual(back.shown(2, 1), "12.5")
        XCTAssertEqual(back.text(3, 0), "007")
        XCTAssertEqual(back.text(5, 3), "son")
    }

    func testCSV() {
        let sheet = Sheet(rows: [["a", "b,c"], ["\"q\"", ""]])
        XCTAssertEqual(SheetFile.csv(sheet), "a,\"b,c\"\n\"\"\"q\"\"\",\n")
    }

    func testWordFileBecomesHTML() throws {
        let blocks = [DocxBlock(type: "p", runs: [.init(text: "Merhaba ", bold: true), .init(text: "dünya")]), DocxBlock(type: "p", runs: [.init(text: "ikinci satır")])]
        let url = folder.appendingPathComponent("w.docx")
        try DocxWriter.write(blocks, to: url) { _ in nil }
        let html = try XCTUnwrap(DocumentImport.html(from: url))
        XCTAssertTrue(html.contains("Merhaba"), html)
        XCTAssertTrue(html.contains("ikinci satır"), html)
        XCTAssertFalse(html.contains("class="), html)
        XCTAssertFalse(html.contains("<span"), html)
    }
}
