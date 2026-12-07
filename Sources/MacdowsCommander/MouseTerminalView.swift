import AppKit
import SwiftTerm

/// The terminal view, with the right and middle buttons passed on to programs that ask for the mouse,
/// such as Midnight Commander (right click marks a file) or tmux. SwiftTerm sends the left button
/// and the wheel but ignores the others, which Terminal.app and iTerm do pass on.
final class MouseTerminalView: LocalProcessTerminalView {
    /// A program that has switched mouse reporting on gets the click, unless Shift is held:
    /// Shift is the usual way to select text anyway.
    private func reports(_ event: NSEvent) -> Bool {
        allowMouseReporting && terminal.mouseMode != .off && !(event.modifierFlags.contains(.shift) && !terminal.mouseShiftCapture)
    }

    /// Where the pointer is, in the program's terms: the column and row of the cell, and the pixel inside the view.
    private func place(of event: NSEvent) -> (col: Int, row: Int, pixelX: Int, pixelY: Int) {
        let point = convert(event.locationInWindow, from: nil)
        let optimal = getOptimalFrameSize()
        let cols = max(1, terminal.cols), rows = max(1, terminal.rows)
        // The width includes room for a scroll bar of the classic kind; the height is exact.
        let reserved = NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        let cellWidth = max(1, (optimal.width - reserved) / CGFloat(cols))
        let cellHeight = max(1, optimal.height / CGFloat(rows))
        let col = min(max(0, Int(point.x / cellWidth)), cols - 1)
        let row = min(max(0, Int((bounds.height - point.y) / cellHeight)), rows - 1)
        return (col, row, Int(min(max(point.x, 0), bounds.width)), Int(bounds.height - min(max(point.y, 0), bounds.height)))
    }

    /// A program numbers the buttons left, middle, right (0, 1, 2); macOS numbers them left, right, middle.
    private enum Button: Int {
        case middle = 1, right = 2
    }

    private func send(_ event: NSEvent, _ button: Button, release: Bool, motion: Bool = false) {
        let flags = event.modifierFlags
        let buttons = terminal.encodeButton(button: button.rawValue, release: release, shift: flags.contains(.shift), meta: flags.contains(.option), control: flags.contains(.control))
        let spot = place(of: event)
        if motion {
            terminal.sendMotion(buttonFlags: buttons, x: spot.col, y: spot.row, pixelX: spot.pixelX, pixelY: spot.pixelY)
        } else {
            terminal.sendEvent(buttonFlags: buttons, x: spot.col, y: spot.row, pixelX: spot.pixelX, pixelY: spot.pixelY)
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        if reports(event) { send(event, .right, release: false) } else { super.rightMouseDown(with: event) }
    }

    override func rightMouseUp(with event: NSEvent) {
        // Mode 9 (X10) only reports presses, as for the left button.
        if reports(event) { if terminal.mouseMode != .x10 { send(event, .right, release: true) } } else { super.rightMouseUp(with: event) }
    }

    override func rightMouseDragged(with event: NSEvent) {
        guard reports(event) else { return super.rightMouseDragged(with: event) }
        if tracksMotion { send(event, .right, release: false, motion: true) }
    }

    // The other buttons: only the middle one (number 2 on a Mac) is passed on.
    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2, reports(event) { send(event, .middle, release: false) } else { super.otherMouseDown(with: event) }
    }

    override func otherMouseUp(with event: NSEvent) {
        if event.buttonNumber == 2, reports(event) { if terminal.mouseMode != .x10 { send(event, .middle, release: true) } } else { super.otherMouseUp(with: event) }
    }

    override func otherMouseDragged(with event: NSEvent) {
        guard event.buttonNumber == 2, reports(event) else { return super.otherMouseDragged(with: event) }
        if tracksMotion { send(event, .middle, release: false, motion: true) }
    }

    /// Moving with a button held is only reported to programs that asked for it.
    private var tracksMotion: Bool { terminal.mouseMode == .buttonEventTracking || terminal.mouseMode == .anyEvent }
}
