import AppKit
import PDFKit
import XCTest
import MacdowsCore
@testable import MacdowsCommander

final class ExportTests: XCTestCase {
    private var folder: URL!
    private var editors: [RichEditorController] = []

    override func setUpWithError() throws {
        folder = URL(fileURLWithPath: "/tmp/mcexport-\(UUID().uuidString.prefix(8))").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        editors.forEach { $0.markClean(); $0.close() }
        editors = []
        try FileManager.default.removeItem(at: folder)
    }

    private func spin(_ what: String, timeout: TimeInterval = 30, until: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if until() { return }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTFail("Timed out: \(what)")
    }

    private func open(_ html: String, name: String = "a.html") throws -> RichEditorController {
        let queue = DispatchQueue(label: "export.test")
        let url = folder.appendingPathComponent(name)
        try Data(html.utf8).write(to: url)
        let target = EditorWindowController.Target(name: name, path: url.path, source: nil, queue: queue)
        let editor = RichEditorController(target: target, file: EditorDocument.decode(Data(html.utf8)), stamp: EditorWindowController.currentStamp(of: target), folder: folder.path, source: nil, queue: queue)
        editors.append(editor)
        var loaded = false
        editor.onLoaded = { loaded = true }
        spin("page loaded") { loaded }
        return editor
    }

    private func saveAs(_ editor: RichEditorController, _ name: String) -> URL {
        let url = folder.appendingPathComponent(name)
        editor.chooseSavePath = { $0(url.path) }
        var result: Bool?
        editor.saveAs { result = $0 }
        spin("save as \(name)") { result != nil }
        XCTAssertEqual(result, true, name)
        return url
    }

    private let sample = """
    <h1>Başlık</h1><p>Merhaba <b>kalın</b> ve <i>eğik</i> &amp; <a href="https://example.com">bağ</a>.</p>
    <ul><li>bir</li><li>iki</li></ul><ol><li>üç</li></ol><div class="callout-box box-blue">kutu</div>
    <table><tr><th>Ad</th><td>Değer</td></tr></table><p><img src="nokta.png"></p>
    """

    private func makePicture() throws {
        let image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in NSColor.red.setFill(); rect.fill(); return true }
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("nokta.png"))
    }

    private func unzip(_ url: URL, _ part: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", url.path, part]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    func testSaveAsWordKeepsStructureAndLeavesTheDocumentAlone() throws {
        try makePicture()
        let editor = try open(sample)
        let title = editor.window?.title
        let url = saveAs(editor, "a.docx")
        let xml = try unzip(url, "word/document.xml")
        for part in ["Heading1", "Başlık", "<w:b/>", "<w:i/>", "<w:hyperlink", "<w:numId w:val=\"1\"/>", "<w:numId w:val=\"2\"/>", "<w:tbl>", "<w:drawing>", "w:fill=\"E3F2FD\""] {
            XCTAssertTrue(xml.contains(part), "\(part) in \(xml)")
        }
        XCTAssertNoThrow(try XMLDocument(xmlString: xml), "well formed")
        let read = try NSAttributedString(url: url, options: [:], documentAttributes: nil)
        for word in ["Başlık", "Merhaba kalın ve eğik & bağ.", "bir", "kutu", "Değer"] { XCTAssertTrue(read.string.contains(word), word) }
        XCTAssertEqual(editor.window?.title, title, "exporting does not switch the document")
        XCTAssertFalse(editor.isDirty)
    }

    func testSaveAsPDFHasTheText() throws {
        let editor = try open(sample)
        editor.showWindow(nil)
        let url = saveAs(editor, "a.pdf")
        let pdf = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertGreaterThan(pdf.pageCount, 0)
        XCTAssertTrue(pdf.string?.contains("Merhaba") == true, pdf.string ?? "")
    }

    func testHtmlAndMarkdownConvertIntoEachOther() throws {
        let editor = try open("<article class=\"theme-balmy\"><h2>Ara</h2><p>metin <b>kalın</b></p></article>")
        let markdown = saveAs(editor, "a.md")
        let text = try String(contentsOf: markdown, encoding: .utf8)
        XCTAssertTrue(text.contains("## Ara") && text.contains("**kalın**"), text)
        let page = saveAs(editor, "b.html")
        let html = try String(contentsOf: page, encoding: .utf8)
        XCTAssertTrue(html.contains("<h2>Ara</h2>"), html)
    }

    func testPrintButtonPrintsThePage() throws {
        let before = Printing.run
        defer { Printing.run = before }
        var titles: [String] = []
        Printing.run = { operation, _ in titles.append(operation.jobTitle ?? "") }
        let editor = try open("<p>yaz</p>")
        editor.printCurrent(nil)
        spin("print asked") { !titles.isEmpty }
    }

    func testPhotoMagicWorksWithLayersAndExports() throws {
        let context = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        let image = context.makeImage()!
        let magic = PhotoMagicController.open(image: image, name: "foto.jpg", folder: folder.path)
        defer { magic.markClean(); magic.close() }
        magic.add(image, name: "ust")
        XCTAssertEqual(magic.picture.layers.count, 2)
        XCTAssertEqual(magic.picture.layers[1].frame.width, 180, accuracy: 0.5, "an added picture fits inside")
        magic.addTextClicked()
        XCTAssertEqual(magic.picture.layers.count, 3)
        XCTAssertNotNil(magic.selectedLayer?.text)
        // Dragging with the move tool moves the layer under the mouse.
        magic.selected = 1
        let start = magic.picture.layers[1].origin
        magic.canvas.press(at: CGPoint(x: 150, y: 80), reach: 2, owner: magic)
        magic.canvas.drag(to: CGPoint(x: 160, y: 85))
        magic.canvas.release()
        XCTAssertEqual(magic.picture.layers[1].origin, CGPoint(x: start.x + 10, y: start.y + 5))
        magic.undoClicked()
        XCTAssertEqual(magic.picture.layers[1].origin, start)
        magic.tool = .rect
        magic.canvas.press(at: CGPoint(x: 0, y: 0), reach: 2, owner: magic)
        magic.canvas.drag(to: CGPoint(x: 50, y: 50))
        magic.canvas.release()
        XCTAssertNotNil(magic.canvas.selection)
        magic.deleteSelection()
        magic.tool = .crop
        XCTAssertNotNil(magic.canvas.cropRect)
        magic.canvas.cropRect = CGRect(x: 0, y: 0, width: 100, height: 60)
        magic.applyCrop()
        XCTAssertEqual([magic.picture.width, magic.picture.height], [100, 60])
        let out = folder.appendingPathComponent("son.webp")
        try magic.write(to: out, format: .webp, quality: 0.9)
        XCTAssertEqual(ImageOps.load(out)?.width, 100)
        XCTAssertFalse(magic.isDirty)
        magic.window?.contentView?.layoutSubtreeIfNeeded()
        if let shot = ProcessInfo.processInfo.environment["MAGIC_SHOT"], let view = magic.window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
            magic.undoClicked()
            magic.tool = .move
            view.cacheDisplay(in: view.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: shot))
        }
    }

    func testOfficeFilesAreRecognised() {
        for name in ["a.pages", "b.DOCX", "c.xlsx", "d.pptx"] { XCTAssertTrue(DocumentPreviewController.isDocument(name), name) }
        XCTAssertFalse(DocumentPreviewController.isDocument("e.txt"))
        XCTAssertEqual(MediaViewerController.freeName("film", "gif", in: folder).lastPathComponent, "film.gif")
        FileManager.default.createFile(atPath: folder.appendingPathComponent("film.gif").path, contents: Data())
        XCTAssertEqual(MediaViewerController.freeName("film", "gif", in: folder).lastPathComponent, "film 2.gif")
    }
}
