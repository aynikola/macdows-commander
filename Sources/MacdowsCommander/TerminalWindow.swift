import AppKit
import MacdowsCore

/// Where a new terminal window goes: against the side of the Macdows window, then against the last one,
/// so the windows form a row. Each is a window of its own afterwards: move it, resize it, close it.
enum DockPlacer {
    static let minimumWidth: CGFloat = 380

    /// `main` and `others` are the frames of the windows already on screen, `screen` the room there is.
    static func frame(main: NSRect, others: [NSRect], screen: NSRect, width: CGFloat = 660) -> NSRect {
        let height = min(main.height, screen.height)
        let top = min(main.maxY, screen.maxY)
        let y = max(screen.minY, top - height)
        let occupied = [main] + others

        func fits(_ rect: NSRect) -> Bool {
            occupied.allSatisfy { rect.intersection($0).width < 2 || rect.intersection($0).height < 2 }
        }
        // To the right of the main window, then of each window that sits beside it, nearest first.
        for edge in occupied.map(\.maxX).sorted() where edge < screen.maxX - 1 {
            let room = screen.maxX - edge
            guard room >= minimumWidth else { continue }
            let rect = NSRect(x: edge, y: y, width: min(width, room), height: height)
            if fits(rect) { return rect }
        }
        // No room on the right: to the left of the leftmost window.
        for edge in occupied.map(\.minX).sorted(by: >) where edge > screen.minX + 1 {
            let room = edge - screen.minX
            guard room >= minimumWidth else { continue }
            let w = min(width, room)
            let rect = NSRect(x: edge - w, y: y, width: w, height: height)
            if fits(rect) { return rect }
        }
        // The screen is full: windows overlap, each a little lower and further in than the last.
        let step = CGFloat(others.count + 1) * 28
        let w = min(width, screen.width)
        let x = min(max(screen.minX, main.minX + step), screen.maxX - w)
        return NSRect(x: x, y: max(screen.minY, top - height - step), width: w, height: height)
    }
}

/// A shell on a saved SSH server in a window of its own.
final class TerminalWindowController: NSWindowController, NSWindowDelegate {
    let site: Site
    let session: TerminalSession
    var onClosed: ((TerminalWindowController) -> Void)?
    private let holder = NSView()

    var isRunning: Bool { session.isRunning }

    init(site: Site, frame: NSRect, start: (TerminalSession) -> Void) {
        self.site = site
        session = TerminalSession(target: .site(site.id), directory: site.path)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 320, height: 200)
        window.title = site.name
        window.subtitle = Self.detail(of: site)
        super.init(window: window)
        window.delegate = self
        // The frame is for the whole window, and the title bar is inside it.
        window.setFrame(frame, display: false)

        holder.wantsLayer = true
        holder.layer?.backgroundColor = Theme.resolved(Theme.terminalBackground).cgColor
        window.contentView = holder
        let view = session.view
        view.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: holder.topAnchor, constant: 4),
            view.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 6),
            view.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -4),
            view.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -4),
        ])
        session.onTerminated = { [weak self] ended in
            ended.view.feed(text: "\r\n[\(L10n.t("terminal.ended"))]\r\n")
            self?.window?.title = (self?.site.name ?? "") + " · " + L10n.t("terminal.ended")
        }
        // Laid out before the shell starts, so its first line already knows the real size.
        holder.layoutSubtreeIfNeeded()
        start(session)
        NotificationCenter.default.addObserver(self, selector: #selector(themeChanged), name: .themeChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(fontChanged), name: .appFontChanged, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    deinit { NotificationCenter.default.removeObserver(self) }

    /// The line under the title: what the window is connected to.
    static func detail(of site: Site) -> String {
        if let command = site.terminalCommand { return command }
        let who = site.user.isEmpty ? site.host : "\(site.user)@\(site.host)"
        return site.port == 22 ? who : "\(who):\(site.port)"
    }

    @objc private func themeChanged() {
        holder.layer?.backgroundColor = Theme.resolved(Theme.terminalBackground).cgColor
        session.applyTheme()
    }

    @objc private func fontChanged() { session.view.font = AppFont.mono }

    func windowWillClose(_ notification: Notification) {
        session.stop()
        onClosed?(self)
    }

    func focus() {
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(session.view)
    }
}
