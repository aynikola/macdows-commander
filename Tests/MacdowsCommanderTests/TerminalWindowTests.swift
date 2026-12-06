import AppKit
import XCTest
import MacdowsCore
@testable import MacdowsCommander

/// Where terminal windows go: against the main window, then each against the last, and the site's own command.
final class TerminalWindowTests: XCTestCase {
    private let wide = NSRect(x: 0, y: 25, width: 3000, height: 1000)

    func testFirstWindowSitsAgainstTheRightEdgeAtTheSameHeight() {
        let main = NSRect(x: 100, y: 200, width: 1280, height: 800)
        let frame = DockPlacer.frame(main: main, others: [], screen: wide)
        XCTAssertEqual(frame.minX, main.maxX)
        XCTAssertEqual(frame.maxY, main.maxY)
        XCTAssertEqual(frame.height, main.height)
    }

    func testNextWindowsFormARowAndNeverOverlap() {
        let main = NSRect(x: 100, y: 200, width: 1280, height: 800)
        var others: [NSRect] = []
        for _ in 0..<2 {
            let next = DockPlacer.frame(main: main, others: others, screen: wide)
            XCTAssertEqual(next.minX, (others.last ?? main).maxX, "each one sticks to the last")
            for other in others + [main] { XCTAssertTrue(next.intersection(other).width < 2) }
            others.append(next)
        }
    }

    func testGoesToTheLeftWhenThereIsNoRoomOnTheRight() {
        let screen = NSRect(x: 0, y: 25, width: 1800, height: 1000)
        let main = NSRect(x: 600, y: 100, width: 1200, height: 800)
        let frame = DockPlacer.frame(main: main, others: [], screen: screen)
        XCTAssertEqual(frame.maxX, main.minX)
        XCTAssertGreaterThanOrEqual(frame.width, DockPlacer.minimumWidth)
    }

    func testFullScreenOverlapsInsteadOfLeavingTheScreen() {
        let screen = NSRect(x: 0, y: 25, width: 1440, height: 875)
        let main = NSRect(x: 0, y: 25, width: 1440, height: 875)
        let frame = DockPlacer.frame(main: main, others: [], screen: screen)
        XCTAssertTrue(screen.contains(frame))
    }

    func testWindowIsRoomyAndRunsTheSitesOwnCommand() throws {
        let site = Site(name: "box", proto: .ssh, host: "", command: "echo macdows-terminal-test; sleep 0.2")
        let controller = TerminalWindowController(site: site, frame: NSRect(x: 0, y: 0, width: 640, height: 400)) { $0.startCommand(site.terminalCommand ?? "") }
        XCTAssertEqual(controller.window?.title, "box")
        XCTAssertEqual(controller.window?.subtitle, "echo macdows-terminal-test; sleep 0.2")
        let end = Date().addingTimeInterval(5)
        while controller.isRunning, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        XCTAssertFalse(controller.isRunning, "the command ended, so the window says so")
        controller.window?.close()
    }

    func testDetailLine() {
        XCTAssertEqual(TerminalWindowController.detail(of: Site(name: "a", proto: .ssh, host: "h", port: 22, user: "u")), "u@h")
        XCTAssertEqual(TerminalWindowController.detail(of: Site(name: "a", proto: .ssh, host: "h", port: 2222, user: "u")), "u@h:2222")
        XCTAssertEqual(TerminalWindowController.detail(of: Site(name: "a", proto: .ssh, host: "h")), "h")
    }

    /// A picture of the main window with three terminals docked beside it, for looking at. MC_SHOT_DIR=/some/folder
    @MainActor func testDockedRowPicture() async throws {
        guard let dir = ProcessInfo.processInfo.environment["MC_SHOT_DIR"] else { throw XCTSkip("Set MC_SHOT_DIR") }
        _ = NSApplication.shared
        Theme.choice = .defaultDark
        let controller = MainWindowController()
        let main = try XCTUnwrap(controller.window)
        let screen = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        main.setFrame(NSRect(x: screen.minX + 40, y: screen.minY + 60, width: 1180, height: 700), display: true)
        var windows: [NSWindow] = [main]
        var docked: [TerminalWindowController] = []
        for name in ["web-server", "database", "staging"] {
            let banner = "printf 'Last login: Mon Dec  7 00:10:00 2026 from 10.0.0.2\\n\\033[1;32mroot@\\033[0m\\033[1;32m\\(name)\\033[0m:~# ls\\nbackups  www  logs\\nroot@\\(name):~# '; sleep 60"
            let site = Site(name: name, proto: .ssh, host: "", command: banner)
            let frame = DockPlacer.frame(main: main.frame, others: docked.compactMap { $0.window?.frame }, screen: screen)
            let terminal = TerminalWindowController(site: site, frame: frame) { $0.startCommand(banner) }
            docked.append(terminal)
            windows.append(terminal.window!)
        }
        for window in windows {
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)
            window.orderFrontRegardless()
        }
        try await Task.sleep(nanoseconds: 1_200_000_000)
        let union = windows.map(\.frame).reduce(windows[0].frame) { $0.union($1) }
        let canvas = NSImage(size: union.size)
        canvas.lockFocus()
        NSColor(white: 0.3, alpha: 1).setFill()
        NSRect(origin: .zero, size: union.size).fill()
        for window in windows {
            guard let shot = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(window.windowNumber), [.boundsIgnoreFraming, .bestResolution]) else { continue }
            NSImage(cgImage: shot, size: window.frame.size).draw(in: NSRect(x: window.frame.minX - union.minX, y: window.frame.minY - union.minY, width: window.frame.width, height: window.frame.height))
        }
        canvas.unlockFocus()
        let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(canvas.tiffRepresentation)))
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: dir).appendingPathComponent("docked.png"))
        docked.forEach { $0.window?.close() }
        controller.window?.close()
    }
}
