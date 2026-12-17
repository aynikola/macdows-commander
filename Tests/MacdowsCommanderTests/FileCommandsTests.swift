import AppKit
import XCTest
import MacdowsCore
@testable import MacdowsCommander

/// The Windows Commander commands: marking by mask, tabs and multi-rename, on a real window that is never shown.
final class FileCommandsTests: XCTestCase {
    private var root: URL!
    private var controller: MainWindowController!

    private func spin(_ what: String, timeout: TimeInterval = 10, until: () -> Bool) {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if until() { return }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        XCTFail("Timed out: \(what)")
    }

    private func key(_ code: UInt16, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: controller.window!.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!
    }

    override func setUpWithError() throws {
        root = URL(fileURLWithPath: "/tmp/mc-cmd-\(UUID().uuidString.prefix(6))").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sub"), withIntermediateDirectories: true)
        for name in ["a.jpg", "b.JPG", "c.png", "d.txt"] {
            try Data(name.utf8).write(to: root.appendingPathComponent(name))
        }
        controller = MainWindowController()
        for panel in [controller.left, controller.right] {
            var loaded = false
            panel.load(path: root.path, select: nil) { _ in loaded = true }
            spin("panel loaded") { loaded }
        }
    }

    override func tearDownWithError() throws {
        controller.window?.close()
        try? FileManager.default.removeItem(at: root)
    }

    func testMarkByMaskInvertAndSameExtension() {
        let panel = controller.left
        panel.mark(matching: "*.jpg", folders: false, on: true)
        XCTAssertEqual(panel.marked, ["a.jpg", "b.JPG"])
        panel.invertMarks()
        XCTAssertEqual(panel.marked, ["c.png", "d.txt"])
        panel.mark(matching: "*", folders: true, on: false)
        XCTAssertTrue(panel.marked.isEmpty)
        panel.select(name: "c.png")
        panel.markSameExtension()
        XCTAssertEqual(panel.marked, ["c.png"])
        // Num* from the keyboard marks everything, and again clears the marks.
        XCTAssertTrue(panel.table.onKey?(key(67)) ?? false)
        XCTAssertEqual(panel.marked, ["sub", "a.jpg", "b.JPG", "c.png", "d.txt"])
        XCTAssertTrue(panel.table.onKey?(key(67)) ?? false)
        XCTAssertTrue(panel.marked.isEmpty)
        // The menu still inverts.
        panel.markSameExtension()
        panel.invertMarks()
        XCTAssertEqual(panel.marked, ["a.jpg", "b.JPG", "d.txt"])
    }

    func testTabsKeepTheirFolders() {
        let panel = controller.left
        panel.newTab()
        XCTAssertEqual(panel.tabs.count, 2)
        var loaded = false
        panel.load(path: root.appendingPathComponent("sub").path, select: nil) { _ in loaded = true }
        spin("sub loaded") { loaded }
        panel.selectTab(0)
        spin("back in the first tab") { panel.path == self.root.path }
        panel.switchTab(by: 1)
        spin("second tab") { panel.path.hasSuffix("/sub") }
        panel.closeTab()
        spin("closed") { panel.path == self.root.path }
        XCTAssertTrue(panel.tabs.isEmpty)
    }

    func testMultiRenameRenamesOnDisk() {
        let entries = controller.left.rows.filter { ["a.jpg", "b.JPG"].contains($0.name) }
        let sheet = MultiRenameSheet(entries: entries, folder: root.path, others: ["c.png", "d.txt", "sub"])
        sheet.nameMask.stringValue = "photo_[C]"
        sheet.extensionMask.stringValue = "jpg"
        sheet.counterDigits.selectItem(at: 1)
        sheet.refresh()
        XCTAssertEqual(sheet.newNames, ["photo_01.jpg", "photo_02.jpg"])
        XCTAssertTrue(sheet.problems.isEmpty)
        sheet.nameMask.stringValue = "c"
        sheet.extensionMask.stringValue = "png"
        sheet.refresh()
        XCTAssertNotNil(sheet.problems[0], "c.png is already in the folder")
    }
}
