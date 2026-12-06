import AppKit
import XCTest
import MacdowsCore
@testable import MacdowsCommander

/// Drives the real window controller without ever showing the window.
final class MainWindowTests: XCTestCase {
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
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        UserDefaults.standard.removeObject(forKey: "favorites.v1")
        root = URL(fileURLWithPath: "/tmp/mc-\(UUID().uuidString.prefix(6))").resolvingSymlinksInPath()
        for folder in ["one", "two"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try Data("x".utf8).write(to: root.appendingPathComponent("file.txt"))
        controller = MainWindowController()
        for panel in [controller.left, controller.right] {
            var loaded = false
            panel.load(path: root.path, select: nil) { _ in loaded = true }
            spin("panel loaded") { loaded }
        }
        controller.window?.contentView?.layoutSubtreeIfNeeded()
    }

    override func tearDownWithError() throws {
        controller.window?.close()
        UserDefaults.standard.removeObject(forKey: "favorites.v1")
        try? FileManager.default.removeItem(at: root)
    }

    /// The rows of a panel: "..", one, two, file.txt.
    func testRightClickMarksTheFileUnderTheMouse() throws {
        let table = controller.left.table
        table.layoutSubtreeIfNeeded()
        let index = try XCTUnwrap(controller.left.rows.firstIndex { $0.name == "file.txt" })
        let point = table.convert(NSPoint(x: 60, y: table.rect(ofRow: index).midY), to: nil)
        let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: controller.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        table.rightMouseDown(with: event)
        XCTAssertEqual(controller.left.marked, ["file.txt"])
        XCTAssertEqual(table.selectedRow, index)
        table.rightMouseDown(with: event)
        XCTAssertTrue(controller.left.marked.isEmpty)
    }

    func testF9OpensTerminalAndCtrlTabMovesTheKeyboard() throws {
        let window = try XCTUnwrap(controller.window)
        window.makeFirstResponder(controller.left.table)
        controller.left.table.keyDown(with: key(101))
        XCTAssertFalse(controller.terminalPane.isHidden)
        XCTAssertTrue(controller.terminalIsFocused)
        let session = try XCTUnwrap(controller.terminalPane.current)
        spin("shell at prompt") { session.isLocalShellIdle }

        window.layoutIfNeeded()
        let terminal = session.view.getTerminal()
        XCTAssertGreaterThan(terminal.rows, 5, "The pane must give the shell real room")

        controller.switchTerminalFocus()
        XCTAssertFalse(controller.terminalIsFocused)
        XCTAssertTrue(window.firstResponder === controller.left.table)

        // Moving the panel moves an idle local shell too.
        var loaded = false
        controller.left.load(path: root.appendingPathComponent("one").path, select: nil) { _ in loaded = true }
        spin("panel moved") { loaded }
        XCTAssertEqual(session.directory, root.appendingPathComponent("one").path)

        // Hiding keeps the shell, and F9 brings the same one back.
        controller.toggleTerminalPane(nil)
        XCTAssertTrue(controller.terminalPane.isHidden)
        XCTAssertTrue(session.isRunning)
        controller.left.table.keyDown(with: key(101))
        XCTAssertTrue(controller.terminalPane.current === session)
    }

    func testFavoritesToggleChipsAndGo() throws {
        controller.window?.makeFirstResponder(controller.left.table)
        let one = root.appendingPathComponent("one").path
        var loaded = false
        controller.left.load(path: one, select: nil) { _ in loaded = true }
        spin("in folder") { loaded }

        let toggle = try XCTUnwrap(controller.favoritesMenu().items.first { $0.title == "favorites.addCurrent" || $0.action != nil && $0.representedObject == nil })
        NSApp.sendAction(toggle.action!, to: toggle.target, from: toggle)
        let saved = FavoritesStore().load()
        XCTAssertEqual(saved.map(\.path), [one])
        XCTAssertNotNil(controller.favoritesMenu().items.first { $0.representedObject as? UUID == saved[0].id })

        var moved = false
        controller.left.load(path: root.path, select: nil) { _ in moved = true }
        spin("moved away") { moved }
        controller.go(to: saved[0], in: controller.left)
        spin("favorite opened") { self.controller.left.path == one }
    }

    func testEnterOpensArchiveAndGoingUpReturns() throws {
        let archive = root.appendingPathComponent("paket.zip")
        try ArchiveCreator.create(format: .zip, names: ["file.txt", "two"], in: root.path, output: archive, isCancelled: { false })
        let panel = controller.left
        controller.window?.makeFirstResponder(panel.table)
        var loaded = false
        panel.load(path: root.path, select: "paket.zip") { _ in loaded = true }
        spin("listed") { loaded }
        XCTAssertEqual(panel.cursorEntry?.name, "paket.zip")

        panel.table.keyDown(with: key(36))
        spin("inside archive") { panel.isInArchive && panel.path == "/" && panel.rows.contains { $0.name == "file.txt" } }
        XCTAssertEqual(panel.rows.first?.name, "..")
        XCTAssertEqual(panel.path, "/")

        // Nothing can change inside: F8 and F7 stop at a notice instead of opening a dialog.
        panel.moveCursor(to: 1)
        panel.table.keyDown(with: key(100))
        panel.table.keyDown(with: key(98))
        XCTAssertNil(controller.window?.attachedSheet)

        // ".." at the top goes back, with the cursor on the archive.
        panel.table.keyDown(with: key(51))
        spin("back in folder") { !panel.isInArchive && panel.path == self.root.path }
        spin("cursor on archive") { panel.cursorEntry?.name == "paket.zip" }
    }

    func testFavoriteOpensLocalFolderFromInsideArchive() throws {
        let archive = root.appendingPathComponent("p.tar")
        try ArchiveCreator.create(format: .tar, names: ["file.txt"], in: root.path, output: archive, isCancelled: { false })
        let panel = controller.left
        var entered = false
        panel.enterArchive(ArchiveSource(file: archive, kind: .tarLike), name: "p.tar") { _ in entered = true }
        spin("inside") { entered }
        let one = root.appendingPathComponent("one").path
        controller.go(to: FavoriteFolder(name: "one", path: one, siteID: nil), in: panel)
        spin("left archive") { !panel.isInArchive && panel.path == one }
    }

    func testBadArchiveShowsNoEntriesAndStaysPut() throws {
        let bad = root.appendingPathComponent("yok.zip")
        let panel = controller.left
        var failure: Error?
        var finished = false
        panel.enterArchive(ArchiveSource(file: bad, kind: .tarLike), name: "yok.zip") { error in
            failure = error
            finished = true
        }
        spin("failed") { finished }
        XCTAssertNotNil(failure)
        XCTAssertFalse(panel.isInArchive)
        XCTAssertEqual(panel.path, root.path)
    }

    /// Off-screen picture for checking the layout by eye: set MC_SNAPSHOT to a file path.
    func testSnapshot() throws {
        guard let path = ProcessInfo.processInfo.environment["MC_SNAPSHOT"] else { throw XCTSkip("MC_SNAPSHOT is not set") }
        let favorites = FavoritesStore()
        ["htdocs", "ab-code", "images", "backup"].forEach { favorites.add(path: "/tmp/\($0)", siteID: nil) }
        controller.reloadFavorites()
        controller.window?.makeFirstResponder(controller.left.table)
        controller.left.table.keyDown(with: key(101))
        let session = try XCTUnwrap(controller.terminalPane.current)
        spin("prompt") { session.isLocalShellIdle }
        session.view.send(txt: "echo merhaba\r")
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let view = try XCTUnwrap(controller.window?.contentView)
        view.layoutSubtreeIfNeeded()
        let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        NSAppearance(named: .darkAqua)!.performAsCurrentDrawingAppearance {
            view.cacheDisplay(in: view.bounds, to: image)
        }
        try image.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    func testF11SharesMarkedFilesOrTheOneUnderTheCursor() throws {
        var shared: [URL] = []
        controller.presentShare = { shared = $0 }
        let panel = controller.left
        panel.select(name: "file.txt")
        panel.table.keyDown(with: key(103))
        XCTAssertEqual(shared.map(\.lastPathComponent), ["file.txt"])
        XCTAssertEqual(controller.functionButtonKeys.contains("F11"), true)
        panel.table.keyDown(with: key(114))
        XCTAssertFalse(panel.marked.isEmpty, "Ins marks it")
        let marked = panel.marked
        panel.select(name: "..")
        panel.table.keyDown(with: key(103))
        XCTAssertEqual(Set(shared.map(\.lastPathComponent)), marked, "marked files win over the cursor")
    }

    func testOpenSameShowsTheActivePanelsFolderInTheOther() throws {
        let sub = root.appendingPathComponent("baska")
        try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let before = controller.right.path
        var done = false
        controller.left.load(path: sub.path, select: nil) { _ in done = true }
        spin("left loaded") { done }
        XCTAssertNotEqual(before, sub.path)
        controller.activate(controller.left)
        controller.left.table.keyDown(with: key(120))
        spin("right follows") { controller.right.path == sub.path }
        XCTAssertTrue(controller.right.source === controller.left.source)
    }

    func testShiftF7MakesAFileAndNeverOverwrites() throws {
        var answer = ("yeni", NewFileKind.md)
        controller.askNewFile = { $0(answer.0, answer.1) }
        controller.active.table.keyDown(with: key(98, flags: .shift))
        let path = URL(fileURLWithPath: controller.active.path).appendingPathComponent("yeni.md")
        spin("created") { FileManager.default.fileExists(atPath: path.path) }
        XCTAssertEqual(try String(contentsOf: path, encoding: .utf8), "# yeni\n\n")
        spin("opened") { EditorWindowController.existing(path: path.path, source: nil) != nil }
        EditorWindowController.existing(path: path.path, source: nil)?.close()

        try "dolu".write(to: path, atomically: true, encoding: .utf8)
        answer = ("yeni.md", .txt)
        controller.active.table.keyDown(with: key(98, flags: .shift))
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        NSApp.windows.compactMap(\.attachedSheet).forEach { $0.sheetParent?.endSheet($0) }
        XCTAssertEqual(try String(contentsOf: path, encoding: .utf8), "dolu")
    }

    func testCompareSaysWhichFileIsNewer() {
        let old = Date(timeIntervalSince1970: 1000), new = Date(timeIntervalSince1970: 5000)
        XCTAssertEqual(CompareWindowController.age(of: new, against: old), .newer)
        XCTAssertEqual(CompareWindowController.age(of: old, against: new), .older)
        XCTAssertEqual(CompareWindowController.age(of: old, against: old.addingTimeInterval(0.5)), .same)
        XCTAssertEqual(CompareWindowController.age(of: nil, against: new), .unknown)
        XCTAssertEqual(CompareWindowController.age(of: new, against: nil), .unknown)
        let a = CompareWindowController.Side(title: "a", text: "x", size: 2048, date: new)
        let b = CompareWindowController.Side(title: "b", text: "y", size: 10, date: old)
        let window = CompareWindowController(left: a, right: b, bytesDiffer: true)
        XCTAssertTrue(window.leftDetails.stringValue.contains(Format.size(2048)))
        XCTAssertTrue(window.leftDetails.stringValue.contains(Format.date(new)))
        XCTAssertTrue(window.leftDetails.stringValue.hasSuffix(L10n.t("compare.newer")))
        XCTAssertTrue(window.rightDetails.stringValue.hasSuffix(L10n.t("compare.older")))
        window.close()
    }

    func testCompareTakesTheSameNameInTheOtherPanel() throws {
        let other = root.appendingPathComponent("karsi")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try "x\ny\n".write(to: other.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
        var done = false
        controller.right.load(path: other.path, select: nil) { _ in done = true }
        spin("right loaded") { done }
        controller.activate(controller.left)
        controller.left.select(name: "file.txt")
        let pair = try XCTUnwrap(controller.comparePair())
        XCTAssertEqual(pair.first.0.name, "file.txt")
        XCTAssertTrue(pair.second.1 === controller.right)
        var shown: CompareWindowController?
        controller.onCompared = { shown = $0 }
        controller.left.table.keyDown(with: key(120, flags: .option))
        spin("compared") { shown != nil }
        XCTAssertFalse(try XCTUnwrap(shown).changes.isEmpty)
        shown?.moveChange(by: 1)
        XCTAssertEqual(shown?.currentChange, 0, "one change wraps round to itself")
        shown?.close()
    }

    func testShiftClickMarksARangeAndCtrlAMarksAll() throws {
        let panel = controller.left
        for name in ["r1.txt", "r2.txt", "r3.txt"] { try "x".write(to: root.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        var done = false
        panel.load(path: panel.path, select: "r1.txt") { _ in done = true }
        spin("loaded") { done }
        let last = try XCTUnwrap(panel.rows.firstIndex { $0.name == "r3.txt" })
        panel.markRange(to: last)
        XCTAssertEqual(panel.marked, ["r1.txt", "r2.txt", "r3.txt"])
        XCTAssertEqual(panel.cursorEntry?.name, "r3.txt")
        panel.clearMarks()
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control, timestamp: 0, windowNumber: controller.window!.windowNumber, context: nil, characters: "\u{01}", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
        panel.table.keyDown(with: event)
        XCTAssertEqual(panel.marked, Set(panel.rows.map(\.name).filter { $0 != ".." }))
        XCTAssertFalse(panel.marked.contains(".."))
        panel.table.keyDown(with: event)
        XCTAssertTrue(panel.marked.isEmpty, "again clears them")
    }

    func testDroppedFilesAreCopiedInAndFoldersTakeThemToo() throws {
        let outside = root.appendingPathComponent("finder")
        let folder = root.appendingPathComponent("klasor")
        for url in [outside, folder] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        let dropped = outside.appendingPathComponent("birakilan.txt")
        try "icerik".write(to: dropped, atomically: true, encoding: .utf8)
        var done = false
        controller.left.load(path: root.path, select: nil) { _ in done = true }
        spin("loaded") { done }

        controller.dropFiles([dropped], into: controller.left, folder: nil, move: false)
        let copied = root.appendingPathComponent("birakilan.txt")
        spin("copied") { FileManager.default.fileExists(atPath: copied.path) }
        XCTAssertEqual(try String(contentsOf: copied, encoding: .utf8), "icerik")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dropped.path), "a plain drop copies")

        controller.dropFiles([dropped], into: controller.left, folder: folder.path, move: true)
        let moved = folder.appendingPathComponent("birakilan.txt")
        spin("moved") { FileManager.default.fileExists(atPath: moved.path) && !FileManager.default.fileExists(atPath: dropped.path) }

        spin("list refreshed") { controller.left.rows.contains { $0.name == "birakilan.txt" } }
        let row = try XCTUnwrap(controller.left.rows.firstIndex { $0.name == "klasor" })
        XCTAssertEqual(controller.left.dropFolder(row: row, operation: .on), folder.path)
        XCTAssertNil(controller.left.dropFolder(row: row, operation: .above))
        let writer = controller.left.tableView(controller.left.table, pasteboardWriterForRow: row) as? NSURL
        XCTAssertEqual(writer?.path, folder.path)
        let parent = try XCTUnwrap(controller.left.rows.firstIndex { $0.name == ".." })
        XCTAssertNil(controller.left.tableView(controller.left.table, pasteboardWriterForRow: parent), "a parent row can't be dragged")
    }

    func testGoToOpensAFolderOrAFilesFolderWithTheFileSelected() throws {
        let deep = root.appendingPathComponent("a b/c")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        let file = deep.appendingPathComponent("yazi.txt")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        let panel = controller.left
        controller.goTo("  \"\(deep.path)/\"  ", in: panel)
        spin("folder") { panel.path == deep.path }
        controller.goTo(root.path, in: panel)
        spin("back") { panel.path == root.path }
        controller.goTo(file.path, in: panel)
        spin("file's folder") { panel.path == deep.path && panel.cursorEntry?.name == "yazi.txt" }
        controller.goTo(root.path, in: panel)
        spin("back again") { panel.path == root.path }
        controller.goTo("a b/c", in: panel)
        spin("relative") { panel.path == deep.path }
    }

    func testPathBoxFollowsTheActivePanelAndEnterGoesThere() throws {
        let deep = root.appendingPathComponent("yol/ic")
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        controller.activate(controller.left)
        var done = false
        controller.left.load(path: root.path, select: nil) { _ in done = true }
        spin("loaded") { done }
        XCTAssertEqual(controller.pathField.stringValue, root.path)
        controller.pathField.stringValue = deep.path
        XCTAssertTrue(controller.control(controller.pathField, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        spin("went there") { controller.left.path == deep.path }
        spin("box updated") { controller.pathField.stringValue == deep.path }
        controller.pathField.stringValue = "/yanlis"
        XCTAssertTrue(controller.control(controller.pathField, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(controller.pathField.stringValue, deep.path, "Esc puts the path back")
        XCTAssertEqual(controller.left.path, deep.path)
    }

    func testSortKeysOrderTheListAndReverseIt() throws {
        let panel = controller.left
        let folder = root.appendingPathComponent("sira")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "kucuk".write(to: folder.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        try String(repeating: "x", count: 500).write(to: folder.appendingPathComponent("c.txt"), atomically: true, encoding: .utf8)
        try "orta metin".write(to: folder.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: folder.appendingPathComponent("c.txt").path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 3000)], ofItemAtPath: folder.appendingPathComponent("a.txt").path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2000)], ofItemAtPath: folder.appendingPathComponent("b.txt").path)
        var done = false
        panel.load(path: folder.path, select: nil) { _ in done = true }
        spin("loaded") { done }
        func files() -> [String] { panel.rows.map(\.name).filter { $0 != ".." } }
        func press(_ key: String) {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control, timestamp: 0, windowNumber: controller.window!.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 18)!
            panel.table.keyDown(with: event)
        }
        XCTAssertEqual(files(), ["a.txt", "b.txt", "c.txt"])
        press("2")
        XCTAssertEqual(files(), ["c.txt", "a.txt", "b.txt"], "largest first")
        press("3")
        XCTAssertEqual(files(), ["a.txt", "b.txt", "c.txt"], "newest first")
        press("3")
        XCTAssertEqual(files(), ["c.txt", "b.txt", "a.txt"], "again reverses")
        press("1")
        XCTAssertEqual(files(), ["a.txt", "b.txt", "c.txt"])
        press("1")
        XCTAssertEqual(files(), ["c.txt", "b.txt", "a.txt"])
    }

    func testRecentSortMixesFoldersAndFilesNewestFirst() throws {
        let panel = controller.left
        let folder = root.appendingPathComponent("karisik")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("eski"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("yeni"), withIntermediateDirectories: true)
        try "x".write(to: folder.appendingPathComponent("orta.txt"), atomically: true, encoding: .utf8)
        for (name, time) in [("eski", 1000.0), ("orta.txt", 2000), ("yeni", 3000)] {
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: time)], ofItemAtPath: folder.appendingPathComponent(name).path)
        }
        var done = false
        panel.load(path: folder.path, select: nil) { _ in done = true }
        spin("loaded") { done }
        func names() -> [String] { panel.rows.map(\.name).filter { $0 != ".." } }
        panel.sort(by: "date")
        XCTAssertEqual(names(), ["yeni", "eski", "orta.txt"], "folders first")
        panel.sort(by: "recent")
        XCTAssertEqual(names(), ["yeni", "orta.txt", "eski"], "mixed, newest on top")
    }

    func testPanelFollowsChangesMadeByOtherPrograms() throws {
        let panel = controller.left
        XCTAssertFalse(panel.rows.contains { $0.name == "disaridan.txt" })
        try "x".write(to: root.appendingPathComponent("disaridan.txt"), atomically: true, encoding: .utf8)
        spin("new file shows up") { panel.rows.contains { $0.name == "disaridan.txt" } }
        try String(repeating: "y", count: 4000).write(to: root.appendingPathComponent("file.txt"), atomically: false, encoding: .utf8)
        spin("size updates") { panel.rows.first { $0.name == "file.txt" }?.size == 4000 }
        try FileManager.default.removeItem(at: root.appendingPathComponent("disaridan.txt"))
        spin("removed file goes") { !panel.rows.contains { $0.name == "disaridan.txt" } }
    }

    func testPathBoxEndsWithTheFileUnderTheCursor() throws {
        controller.activate(controller.left)
        controller.left.select(name: "file.txt")
        XCTAssertEqual(controller.pathField.stringValue, root.appendingPathComponent("file.txt").path)
        controller.left.select(name: "..")
        XCTAssertEqual(controller.pathField.stringValue, root.path)
    }

    func testRenameInPlaceRenamesOnlyThatRowAndRefusesTakenNames() throws {
        let panel = controller.left
        controller.activate(panel)
        panel.select(name: "file.txt")
        let row = panel.table.selectedRow
        let nameColumn = panel.table.tableColumns.first { $0.identifier.rawValue == "name" }
        XCTAssertFalse(panel.tableView(panel.table, shouldEdit: nameColumn, row: row), "no typing in names until the slow click")
        panel.beginRename(row: row)
        XCTAssertTrue(panel.tableView(panel.table, shouldEdit: nameColumn, row: row))
        XCTAssertFalse(panel.tableView(panel.table, shouldEdit: nameColumn, row: row - 1))
        panel.tableView(panel.table, setObjectValue: "yeni.txt", for: nameColumn, row: row)
        spin("renamed") { panel.rows.contains { $0.name == "yeni.txt" } }
        XCTAssertFalse(panel.tableView(panel.table, shouldEdit: nameColumn, row: row), "one name only")
        controller.rename(panel.rows.first { $0.name == "yeni.txt" }!, to: "one", in: panel)
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("yeni.txt").path), "a taken name is refused")
    }

    func testF12ShowsTheFolderInFinderWithTheCursorFileSelected() throws {
        var shown: [URL] = []
        controller.revealInFinder = { shown = $0 }
        let panel = controller.left
        var done = false
        panel.load(path: root.path, select: "file.txt") { _ in done = true }
        spin("loaded") { done }
        panel.table.keyDown(with: key(111, flags: .shift))
        XCTAssertEqual(shown.map(\.path), [root.appendingPathComponent("file.txt").path])
        panel.select(name: "..")
        panel.table.keyDown(with: key(111, flags: .shift))
        XCTAssertEqual(shown.map(\.path), [root.path], "on .. the folder itself opens")
        XCTAssertTrue(controller.functionButtonKeys.contains("F12"))
        shown = []
        panel.table.keyDown(with: key(111))
        XCTAssertTrue(shown.isEmpty, "plain F12 no longer opens Finder")
        XCTAssertEqual(controller.sidePaneTitle, L10n.t("side.ai"), "it opens the AI pane instead")
        XCTAssertTrue(controller.sidePaneHostPanel === controller.right, "over the panel that is not active")
        panel.table.keyDown(with: key(53))
        XCTAssertNil(controller.sidePaneTitle, "Esc closes it")
    }

    func testCtrlQShowsTheSizeInTheOtherPanelAndFollowsTheCursor() throws {
        let small = root.appendingPathComponent("kucuk"), big = root.appendingPathComponent("buyuk")
        for folder in [small, big] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        try Data(count: 1000).write(to: small.appendingPathComponent("a.bin"))
        try Data(count: 5000).write(to: big.appendingPathComponent("b.bin"))
        let panel = controller.left
        controller.activate(panel)
        var done = false
        panel.load(path: root.path, select: "kucuk") { _ in done = true }
        spin("loaded") { done }
        panel.table.keyDown(with: key(12, flags: .control))
        XCTAssertTrue(controller.sidePaneHostPanel === controller.right, "the size appears in the right panel")
        spin("small folder counted") { controller.sideInfoText?.contains(Format.exact(1000)) == true }
        XCTAssertTrue(controller.sideInfoText?.contains("kucuk") == true)
        panel.select(name: "buyuk")
        spin("big folder counted as the cursor moves") { controller.sideInfoText?.contains(Format.exact(5000)) == true }
        XCTAssertNotNil(controller.sidePaneTitle, "it stays until Esc")
        panel.table.keyDown(with: key(125))
        XCTAssertNotNil(controller.sidePaneTitle)
        panel.table.keyDown(with: key(53))
        XCTAssertNil(controller.sidePaneTitle)
    }

    func testOptionF3PreviewsInTheOtherPanelAndFollowsTheArrowKeys() throws {
        try "merhaba onizleme".write(to: root.appendingPathComponent("not.txt"), atomically: true, encoding: .utf8)
        let image = NSImage(size: NSSize(width: 20, height: 20), flipped: false) { rect in NSColor.red.setFill(); rect.fill(); return true }
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])).write(to: root.appendingPathComponent("resim.png"))
        let panel = controller.left
        controller.activate(panel)
        var done = false
        panel.load(path: root.path, select: "not.txt") { _ in done = true }
        spin("loaded") { done }
        panel.table.keyDown(with: key(99, flags: .option))
        XCTAssertEqual(controller.sidePaneTitle, L10n.t("side.preview"))
        XCTAssertTrue(controller.sidePaneHostPanel === controller.right)
        spin("text shown") { controller.sidePreview?.kind == .text && controller.sidePreview?.shownText.contains("merhaba onizleme") == true }
        panel.select(name: "resim.png")
        spin("image shown as the cursor moves") { controller.sidePreview?.kind == .image }
        panel.select(name: "one")
        spin("a folder lists what is in it") { controller.sidePreview?.kind == .text }
        panel.table.keyDown(with: key(99, flags: .option))
        XCTAssertNil(controller.sidePaneTitle, "the same key again closes it")
    }

    func testPreviewingABigPictureLeavesTheWindowAndPanelsTheSameSize() throws {
        let image = NSImage(size: NSSize(width: 3000, height: 2200), flipped: false) { rect in NSColor.blue.setFill(); rect.fill(); return true }
        let tiff = try XCTUnwrap(image.tiffRepresentation)
        try XCTUnwrap(NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])).write(to: root.appendingPathComponent("buyuk.png"))
        try "kisa".write(to: root.appendingPathComponent("not.txt"), atomically: true, encoding: .utf8)
        let panel = controller.left
        controller.activate(panel)
        var done = false
        panel.load(path: root.path, select: "not.txt") { _ in done = true }
        spin("loaded") { done }
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()
        let size = window.frame.size
        let widths = [controller.left.view.frame.width, controller.right.view.frame.width]
        panel.table.keyDown(with: key(99, flags: .option))
        for name in ["buyuk.png", "not.txt", "buyuk.png"] {
            panel.select(name: name)
            spin("\(name) shown") { controller.sidePreview?.kind == (name.hasSuffix("png") ? .image : .text) }
            window.layoutIfNeeded()
            XCTAssertEqual(window.frame.size, size, "the window keeps its size with \(name)")
            XCTAssertEqual([controller.left.view.frame.width, controller.right.view.frame.width], widths, "the panels keep their width with \(name)")
        }
    }

    func testGitButtonsAreListedAndChangesWaitForEnter() {
        let commands = Dictionary(uniqueKeysWithValues: TerminalPane.gitCommands.map { ($0.title, $0) })
        for title in ["status", "diff", "log", "branch"] { XCTAssertEqual(commands[title]?.run, true, title) }
        for title in ["add .", "commit", "pull", "push", "switch"] { XCTAssertEqual(commands[title]?.run, false, title) }
    }

    func testF4OpensTheBuiltInEditorOnce() {
        UserDefaults.standard.removeObject(forKey: "editorBuiltIn")
        let panel = controller.left
        panel.select(name: "file.txt")
        panel.table.keyDown(with: key(118))
        spin("editor opened") { !EditorWindowController.openEditors.isEmpty }
        let editor = EditorWindowController.openEditors[0]
        defer { editor.close() }
        XCTAssertEqual(editor.textView.string, "x")
        panel.table.keyDown(with: key(118))
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(EditorWindowController.openEditors.count, 1, "the same file comes to the front instead")
    }

    func testSameLetterMovesToTheNextMatch() throws {
        for name in ["apple.txt", "avocado.txt", "banana.txt", "Äpfel.txt", "İzmir.txt"] {
            try Data().write(to: root.appendingPathComponent(name))
        }
        let panel = controller.left
        var loaded = false
        panel.reload { _ in loaded = true }
        spin("reloaded") { loaded }
        func press(_ letter: String) -> String? {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: controller.window!.windowNumber, context: nil, characters: letter, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: 0)!
            panel.table.keyDown(with: event)
            return panel.cursorEntry?.name
        }
        panel.moveCursor(to: 0)
        XCTAssertEqual(press("a"), "apple.txt")
        XCTAssertEqual(press("a"), "avocado.txt", "the same letter goes on")
        XCTAssertEqual(press("a"), "apple.txt", "and wraps around")
        RunLoop.main.run(until: Date().addingTimeInterval(1.1))
        XCTAssertEqual(press("a"), "avocado.txt", "a pause still moves on")
        RunLoop.main.run(until: Date().addingTimeInterval(1.1))
        XCTAssertEqual(press("b"), "banana.txt")
        XCTAssertEqual(press("a"), "banana.txt", "another letter narrows the search")
        XCTAssertEqual(press("n"), "banana.txt")
        RunLoop.main.run(until: Date().addingTimeInterval(1.1))
        XCTAssertEqual(press("i"), "İzmir.txt", "Turkish letters match")
        RunLoop.main.run(until: Date().addingTimeInterval(1.1))
        XCTAssertEqual(press("q"), "İzmir.txt", "no match leaves the cursor")
    }

    func testTagDotsCountEachColorOnceAndSurviveCopyingTheCell() {
        let bits = TaggedNameCell.bits(for: [FileTag(name: "Red", color: 6), FileTag(name: "Proje", color: 0), FileTag(name: "Kirmizi", color: 6), FileTag(name: "Blue", color: 4)])
        XCTAssertEqual(bits, (1 << 6) | (1 << 4))
        // AppKit copies cells while clicking rows; with tags set this once crashed the app.
        let cell = TaggedNameCell()
        for round in 0..<200 {
            cell.tagBits = round.isMultiple(of: 2) ? bits : 0
            let copy = cell.copy() as! TaggedNameCell
            copy.tagBits = TaggedNameCell.bits(for: [FileTag(name: "Green", color: 2)])
            XCTAssertEqual(cell.tagBits, round.isMultiple(of: 2) ? bits : 0)
        }
    }

    func testSplitBarMovesTheDividerAndIsRemembered() throws {
        let suite = "split-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let left = NSView(), right = NSView()
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 1008, height: 300))
        let split = PanelSplitView(left: left, right: right, defaults: defaults)
        host.addSubview(split)
        NSLayoutConstraint.activate([
            split.leadingAnchor.constraint(equalTo: host.leadingAnchor), split.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            split.topAnchor.constraint(equalTo: host.topAnchor), split.bottomAnchor.constraint(equalTo: host.bottomAnchor),
        ])
        func widths() -> (CGFloat, CGFloat) { host.layoutSubtreeIfNeeded(); return (left.frame.width, right.frame.width) }
        XCTAssertEqual(widths().0, 500, accuracy: 1)
        XCTAssertEqual(widths().1, 500, accuracy: 1)
        split.drag(toX: 304)  // pointer at 304: the left panel ends at 300
        XCTAssertEqual(widths().0, 300, accuracy: 1)
        XCTAssertEqual(widths().1, 700, accuracy: 1)
        split.drag(toX: -50)
        XCTAssertEqual(split.ratio, PanelSplitView.limits.lowerBound, "cannot be dragged shut")
        split.drag(toX: 5000)
        XCTAssertEqual(split.ratio, PanelSplitView.limits.upperBound)
        split.drag(toX: 504)
        XCTAssertEqual(PanelSplitView(left: NSView(), right: NSView(), defaults: defaults).ratio, split.ratio, accuracy: 0.001, "the next start opens the same")
        split.reset()
        XCTAssertEqual(widths().0, 500, accuracy: 1)
    }

    func testPanelsOpenWhereTheyWereAndFallBackWhenAFolderIsGone() throws {
        let home = "/Users/nobody"
        XCTAssertEqual(LastFolders.resolve(saved: root.path, home: home), root.path)
        XCTAssertEqual(LastFolders.resolve(saved: root.appendingPathComponent("one/silinmis/derin").path, home: home), root.appendingPathComponent("one").path)
        XCTAssertEqual(LastFolders.resolve(saved: root.appendingPathComponent("file.txt").path, home: home), root.path, "a file is not a folder")
        XCTAssertEqual(LastFolders.resolve(saved: nil, home: home), home)
        XCTAssertEqual(LastFolders.resolve(saved: "goreli/yol", home: home), home)
    }

    func testClosingAndReopeningRestoresEachPanelsFolder() throws {
        let key = "lastFolders.v1"
        let before = UserDefaults.standard.object(forKey: key)
        defer { if let before { UserDefaults.standard.set(before, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) } }
        var done = false
        controller.left.load(path: root.appendingPathComponent("one").path, select: nil) { _ in done = true }
        spin("left loaded") { done }
        done = false
        controller.right.load(path: root.appendingPathComponent("two").path, select: nil) { _ in done = true }
        spin("right loaded") { done }
        let reopened = MainWindowController()
        defer { reopened.window?.close() }
        // The first load of each panel must open the remembered folder too, not the home folder.
        let settle = Date().addingTimeInterval(0.8)
        while Date() < settle { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertEqual(reopened.left.path, root.appendingPathComponent("one").path)
        XCTAssertEqual(reopened.right.path, root.appendingPathComponent("two").path)
    }

    func testManualLinksToGitHub() {
        let rendered = HelpWindowController.render("See https://github.com/aynikola/macdows-commander here")
        let start = (rendered.string as NSString).range(of: "https://").location
        XCTAssertEqual(rendered.attribute(.link, at: start, effectiveRange: nil) as? URL, AppVersion.repository)
    }

    func testManualHasEveryLanguageAndRenders() throws {
        let resources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
        for language in ["en", "tr"] {
            let text = try String(contentsOf: resources.appendingPathComponent("\(language).lproj/Manual.txt"), encoding: .utf8)
            for key in ["⌥F1", "⌥F5", "⌥F7", "⌘K", "⌃G"] { XCTAssertTrue(text.contains(key), "\(language) lacks \(key)") }
            let rendered = HelpWindowController.render(text).string
            XCTAssertFalse(rendered.contains(" | "))
            XCTAssertFalse(rendered.contains("# "))
        }
    }

    func testDefaultFontsExistAndDatesFit() throws {
        UserDefaults.standard.removeObject(forKey: "font.family")
        XCTAssertEqual(AppFont.list().familyName, "Verdana", "not San Francisco")
        XCTAssertEqual(AppFont.mono.familyName, "Menlo")
        for family in AppFont.families where family != AppFont.systemFamily {
            XCTAssertEqual(NSFont(name: family, size: 14)?.familyName, family)
        }
        let column = try XCTUnwrap(controller.left.table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("date")))
        let width = (Format.date(Date()) as NSString).size(withAttributes: [.font: AppFont.digits]).width
        XCTAssertLessThan(width, column.width)
    }

    /// FTP, FTPS and SFTP are one list. SSH terminals are another, with their own store and their own place to add them.
    func testFTPListHasFTPAndSFTPAndSSHListIsSeparate() {
        let sites = SiteStore(), ssh = SSHStore()
        let savedSites = sites.load(), savedSSH = ssh.load()
        defer { sites.save(savedSites); ssh.save(savedSSH) }
        sites.save([Site(name: "FtpOnly", proto: .ftp, host: "f", user: "u"), Site(name: "ViaSftp", proto: .ssh, host: "s", user: "v")])
        ssh.save([SSHConnection(name: "Terminal1", host: "t.example", user: "root")])
        let ftp = controller.ftpMenu().items.map(\.title)
        XCTAssertTrue(ftp.contains { $0.contains("FtpOnly") && $0.contains("u@f") }, "\(ftp)")
        XCTAssertTrue(ftp.contains { $0.contains("ViaSftp") && $0.contains("SFTP") }, "SFTP sits with FTP: \(ftp)")
        XCTAssertFalse(ftp.contains { $0.contains("Terminal1") }, "SSH terminals are not in the FTP list: \(ftp)")
        let terminal = controller.terminalMenu().items.map(\.title)
        XCTAssertTrue(terminal.contains { $0.contains("Terminal1") && $0.contains("root@t.example") }, "\(terminal)")
        XCTAssertFalse(terminal.contains { $0.contains("FtpOnly") || $0.contains("ViaSftp") }, "no file servers in the SSH list: \(terminal)")
        XCTAssertFalse(controller.terminalMenu().items.contains { $0.isAlternate }, "nothing hidden behind a held key")
    }

    func testSSHMenuShowsConnectionsAndHasWhereToAddThem() {
        let ssh = SSHStore()
        let saved = ssh.load()
        defer { ssh.save(saved) }
        let gate = SSHConnection(name: "Gecit", host: "gate", user: "a")
        let target = SSHConnection(name: "Hacettepe", host: "h.example", user: "b", keyFile: "/k/lab.pem", jumpID: gate.id)
        ssh.save([gate, target, SSHConnection(name: "Elle", command: "ssh -p 2222 root@box"), SSHConnection(name: "Bos")])
        let menu = controller.terminalMenu()
        let titles = menu.items.map(\.title)
        XCTAssertTrue(titles.contains { $0.contains("Hacettepe") && $0.contains("b@h.example") && $0.contains("lab.pem") && $0.contains("Gecit") }, "\(titles)")
        XCTAssertTrue(titles.contains { $0.contains("Elle") && $0.contains("ssh -p 2222 root@box") }, "\(titles)")
        XCTAssertFalse(titles.contains { $0.contains("Bos") }, "a connection with nothing to connect to is not offered")
        XCTAssertEqual(menu.items[1].keyEquivalent, "2")
        XCTAssertTrue(menu.items.contains { $0.action == #selector(MainWindowController.newSSHConnectionClicked(_:)) }, "a place to add one")
        XCTAssertTrue(menu.items.contains { $0.action == #selector(MainWindowController.manageSSHClicked(_:)) })
    }

    func testEmptySSHListSaysSoAndStillOffersToAdd() {
        let ssh = SSHStore()
        let saved = ssh.load()
        defer { ssh.save(saved) }
        ssh.save([])
        let menu = controller.terminalMenu()
        XCTAssertFalse(menu.items[0].isEnabled)
        XCTAssertTrue(menu.items.contains { $0.action == #selector(MainWindowController.newSSHConnectionClicked(_:)) })
    }
}
