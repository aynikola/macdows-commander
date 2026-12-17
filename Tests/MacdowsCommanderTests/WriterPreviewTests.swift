import AppKit
import XCTest
import MacdowsCore
@testable import MacdowsCommander

final class WriterPreviewTests: XCTestCase {
    private var folder: URL!
    private var editor: RichEditorController?

    override func setUpWithError() throws {
        folder = URL(fileURLWithPath: "/tmp/mcprev-\(UUID().uuidString.prefix(8))").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        UserDefaults.standard.set(true, forKey: "writer.showsPreview")
    }

    override func tearDownWithError() throws {
        editor?.markClean()
        editor?.close()
        try FileManager.default.removeItem(at: folder)
    }

    private func spin(_ what: String, timeout: TimeInterval = 20, until: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if until() { return }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTFail("Timed out: \(what)")
    }

    private func previewText(_ editor: RichEditorController) -> String {
        var text = ""
        var done = false
        editor.previewWeb?.evaluateJavaScript("document.body ? document.body.innerText : ''") { value, _ in text = value as? String ?? ""; done = true }
        spin("preview text") { done }
        return text
    }

    func testPreviewShowsWhatIsTypedAndCanBeSwitchedOff() throws {
        let queue = DispatchQueue(label: "preview.test")
        let html = "<html><body><article class=\"theme-balmy\"><p>birinci</p></article></body></html>"
        let url = folder.appendingPathComponent("a.html")
        try Data(html.utf8).write(to: url)
        let target = EditorWindowController.Target(name: "a.html", path: url.path, source: nil, queue: queue)
        let opened = RichEditorController(target: target, file: EditorDocument.decode(Data(html.utf8)), stamp: EditorWindowController.currentStamp(of: target), folder: folder.path, source: nil, queue: queue)
        editor = opened
        var loaded = false
        opened.onLoaded = { loaded = true }
        spin("page") { loaded }
        spin("first preview") { self.previewText(opened).contains("birinci") }
        opened.evaluate("mc.setContent('<p>ikinci paragraf</p>')")
        opened.updatePreview()
        spin("changed preview") { self.previewText(opened).contains("ikinci paragraf") }
        opened.setPreview(false)
        XCTAssertEqual(opened.previewWeb?.isHidden, true)
    }

    func testRelativePathsForPictures() {
        XCTAssertEqual(ImagePicker.relativePath(from: "/site/pages", to: "/site/pages/img/a b.png"), "img/a%20b.png")
        XCTAssertEqual(ImagePicker.relativePath(from: "/site/pages", to: "/site/img/a.png"), "../img/a.png")
        XCTAssertEqual(ImagePicker.relativePath(from: "/site", to: "/other/a.png"), "../other/a.png")
    }
}
