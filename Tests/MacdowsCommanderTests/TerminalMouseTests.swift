import AppKit
import XCTest
import MacdowsCore
import SwiftTerm
@testable import MacdowsCommander

/// Right and middle clicks reach a program that asked for the mouse, as in Midnight Commander.
@MainActor
final class TerminalMouseTests: XCTestCase {
    private final class Recorder: TerminalViewDelegate {
        var sent: [String] = []
        func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {}
        func setTerminalTitle(source: TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
        func send(source: TerminalView, data: ArraySlice<UInt8>) { sent.append(String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\u{1b}", with: "ESC")) }
        func scrolled(source: TerminalView, position: Double) {}
        func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {}
        func bell(source: TerminalView) {}
        func clipboardCopy(source: TerminalView, content: Data) {}
        func clipboardRead(source: TerminalView) -> Data? { nil }
        func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
        func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    }

    private var window: NSWindow!
    private var view: MouseTerminalView!
    private let recorder = Recorder()

    override func setUp() {
        _ = NSApplication.shared
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 400), styleMask: [.titled], backing: .buffered, defer: false)
        view = MouseTerminalView(frame: NSRect(x: 0, y: 0, width: 800, height: 400))
        window.contentView = view
        view.terminalDelegate = recorder
    }

    override func tearDown() { window.close() }

    private func event(_ type: NSEvent.EventType, x: CGFloat, y: CGFloat, flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y), modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }

    func testRightClickIsSentWhenTheProgramAsksForTheMouse() {
        // What Midnight Commander switches on: button reporting, and the SGR way of writing positions.
        view.feed(text: "\u{1b}[?1000h\u{1b}[?1006h")
        view.rightMouseDown(with: event(.rightMouseDown, x: 40, y: 380))
        view.rightMouseUp(with: event(.rightMouseUp, x: 40, y: 380))
        XCTAssertEqual(recorder.sent.count, 2, "\(recorder.sent)")
        XCTAssertTrue(recorder.sent[0].hasPrefix("ESC[<2;") && recorder.sent[0].hasSuffix("M"), "button 2 pressed: \(recorder.sent)")
        // The release is a lowercase "m", written the way SwiftTerm writes the left button's release too.
        XCTAssertTrue(recorder.sent[1].hasPrefix("ESC[<") && recorder.sent[1].hasSuffix("m"), "released: \(recorder.sent)")
    }

    func testMiddleClickIsButtonOne() {
        view.feed(text: "\u{1b}[?1000h\u{1b}[?1006h")
        // A synthetic event carries no button number, so the middle button's number on a Mac is made explicit here.
        view.otherMouseDown(with: MiddleEvent.make(window: window))
        XCTAssertTrue(recorder.sent.first?.hasPrefix("ESC[<1;") == true, "\(recorder.sent)")
    }

    func testThePositionIsTheCellUnderThePointer() {
        view.feed(text: "\u{1b}[?1000h\u{1b}[?1006h")
        let cols = view.terminal.cols, rows = view.terminal.rows
        // The top left corner is the first column of the first row, the bottom right the last.
        view.rightMouseDown(with: event(.rightMouseDown, x: 2, y: 398))
        view.rightMouseDown(with: event(.rightMouseDown, x: 790, y: 2))
        XCTAssertTrue(recorder.sent[0].hasPrefix("ESC[<2;1;1M"), "\(recorder.sent[0])")
        let last = recorder.sent[1]
        XCTAssertTrue(last.contains(";\(rows)M") || last.contains(";\(rows - 1)M"), "last row \(rows): \(last)")
        XCTAssertGreaterThan(cols, 40)
    }

    func testNothingIsSentWhenNoProgramAskedForTheMouseOrShiftIsHeld() {
        view.rightMouseDown(with: event(.rightMouseDown, x: 40, y: 380))
        XCTAssertTrue(recorder.sent.isEmpty, "a plain shell does not get mouse reports")
        view.feed(text: "\u{1b}[?1000h\u{1b}[?1006h")
        view.rightMouseDown(with: event(.rightMouseDown, x: 40, y: 380, flags: .shift))
        XCTAssertTrue(recorder.sent.isEmpty, "Shift keeps the click for the terminal")
    }
}

/// An otherMouseDown that says it is the middle button, as a real one does.
private enum MiddleEvent {
    static func make(window: NSWindow) -> NSEvent {
        let cg = CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown, mouseCursorPosition: .zero, mouseButton: .center)!
        cg.setIntegerValueField(.mouseEventButtonNumber, value: 2)
        cg.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(window.windowNumber))
        return NSEvent(cgEvent: cg)!
    }
}

/// The real thing: Midnight Commander in the terminal view, marked with a right click. Skipped where mc is not installed.
@MainActor
final class MidnightCommanderMouseTests: XCTestCase {
    func testRightClickMarksAFileInMidnightCommander() async throws {
        guard let mc = ["/opt/homebrew/bin/mc", "/usr/local/bin/mc", "/usr/bin/mc"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { throw XCTSkip("mc is not installed") }
        _ = NSApplication.shared
        let folder = URL(fileURLWithPath: "/tmp/mc-mouse-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["alpha.txt", "beta.txt", "gamma.txt"] { try String(repeating: "x", count: 1234).write(to: folder.appendingPathComponent(name), atomically: true, encoding: .utf8) }

        let command = "cd '\(folder.path)' && \(mc) -b '\(folder.path)' '\(folder.path)'"
        let controller = TerminalWindowController(connection: SSHConnection(name: "mc", command: command), frame: NSRect(x: 0, y: 0, width: 960, height: 560)) { $0.startCommand(command) }
        let session = controller.session
        let window = try XCTUnwrap(controller.window)
        func screen() -> String { String(decoding: session.view.getTerminal().getBufferAsData(), as: UTF8.self) }
        for _ in 0..<80 where !screen().contains("beta.txt") { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertTrue(screen().contains("beta.txt"), "mc started: \(screen().prefix(300))")

        XCTAssertFalse(screen().contains("in 1 file"), "nothing is marked before the click")
        // Right click on the row of beta.txt: find which row it is on.
        let rows = screen().components(separatedBy: "\n")
        let row = try XCTUnwrap(rows.firstIndex { $0.contains("beta.txt") })
        let optimal = session.view.getOptimalFrameSize()
        let cellHeight = optimal.height / CGFloat(session.view.terminal.rows)
        let y = session.view.bounds.height - (CGFloat(row) + 0.5) * cellHeight
        let click = NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 60, y: y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        session.view.rightMouseDown(with: click)
        session.view.rightMouseUp(with: NSEvent.mouseEvent(with: .rightMouseUp, location: NSPoint(x: 60, y: y), modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        // mc says how much is marked under the panel: "1,234 bytes in 1 file".
        for _ in 0..<40 where !screen().contains("in 1 file") { try await Task.sleep(nanoseconds: 100_000_000) }
        let after = screen()
        session.stop()
        window.close()
        XCTAssertTrue(after.contains("in 1 file"), "mc marked the file under the right click:\n\(after)")
    }
}
