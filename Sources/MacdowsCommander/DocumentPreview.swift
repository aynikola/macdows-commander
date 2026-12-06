import AppKit
import Quartz
import UniformTypeIdentifiers

/// F3 on a Pages, Word, Excel or PowerPoint file (and their relatives), drawn by the system's Quick Look.
final class DocumentPreviewController: NSWindowController, NSWindowDelegate {
    static let extensions: Set<String> = ["pages", "numbers", "key", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "odt", "ods", "odp", "rtf"]
    /// The ones the system can lay out as text, and so print from here.
    private static let printable: Set<String> = ["doc", "docx", "odt", "rtf"]

    static func isDocument(_ name: String) -> Bool { extensions.contains((name as NSString).pathExtension.lowercased()) }

    var onClosed: (() -> Void)?
    var onIndexChange: ((String) -> Void)?

    private let items: [ViewerItem]
    private(set) var index: Int
    private let preview = QLPreviewView(frame: .zero, style: .normal)!
    private(set) var shownURL: URL?
    private var token = 0

    init(items: [ViewerItem], start: Int) {
        self.items = items
        index = start
        let window = KeyFirstWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 760), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        Theme.apply(to: window)
        super.init(window: window)
        window.delegate = self
        window.onKey = { [weak self] in self?.handleKey($0) ?? false }
        guard let content = window.contentView else { return }
        let bar = NSStackView(views: [
            ImageEditUI.button("◀", self, #selector(previousClicked)), ImageEditUI.button("▶", self, #selector(nextClicked)),
            ImageEditUI.button("🖨 " + L10n.t("print.button"), tip: "⌘P", self, #selector(printCurrent(_:))),
            ImageEditUI.button(L10n.t("doc.open"), self, #selector(openClicked)), NSView(),
        ])
        bar.spacing = 6
        bar.edgeInsets = NSEdgeInsets(top: 5, left: 8, bottom: 5, right: 8)
        bar.translatesAutoresizingMaskIntoConstraints = false
        preview.translatesAutoresizingMaskIntoConstraints = false
        preview.shouldCloseWithWindow = false
        preview.fitsAvailableRoom()
        content.addSubview(bar)
        content.addSubview(preview)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: content.topAnchor),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            preview.topAnchor.constraint(equalTo: bar.bottomAnchor),
            preview.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            preview.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        window.setContentSize(NSSize(width: 900, height: 760))
        window.center()
        ViewerChrome.installShare(on: window, target: self, action: #selector(shareClicked(_:)))
        show(index: start)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    @objc private func shareClicked(_ sender: NSButton) {
        items[index].fetch { url in
            guard let url else { return }
            DispatchQueue.main.async { ViewerChrome.present([url], from: sender) }
        }
    }

    private func show(index newIndex: Int) {
        guard items.indices.contains(newIndex) else { return }
        index = newIndex
        token += 1
        let current = token
        let item = items[newIndex]
        window?.title = "\(item.name) — \(newIndex + 1) / \(items.count)"
        onIndexChange?(item.name)
        ViewerChrome.setPath(item, on: window)
        shownURL = nil
        preview.previewItem = nil
        item.fetch { [weak self] url in
            DispatchQueue.main.async {
                guard let self, self.token == current, let url else { return }
                self.shownURL = url
                self.preview.previewItem = url as NSURL
            }
        }
    }

    @objc private func previousClicked() { show(index: index - 1) }
    @objc private func nextClicked() { show(index: index + 1) }

    @objc private func openClicked() {
        if let shownURL { NSWorkspace.shared.open(shownURL) }
    }

    @objc func printCurrent(_ sender: Any?) {
        guard let url = shownURL else { return }
        if Self.printable.contains(url.pathExtension.lowercased()), let text = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) {
            Printing.text(text, title: url.lastPathComponent, window: window)
            return
        }
        // Spreadsheets, slides and Pages documents are printed by their own program.
        let alert = NSAlert()
        alert.messageText = L10n.t("print.needsApp", url.lastPathComponent)
        alert.addButton(withTitle: L10n.t("doc.open"))
        alert.addButton(withTitle: L10n.t("common.cancel"))
        guard let window else { return }
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { NSWorkspace.shared.open(url) }
        }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        if flags == .command, event.charactersIgnoringModifiers?.lowercased() == "p" {
            printCurrent(nil)
            return true
        }
        guard flags.isEmpty else { return false }
        switch event.keyCode {
        case 53, 99: window?.performClose(nil)
        case 123, 51: show(index: index - 1)
        case 124, 49: show(index: index + 1)
        default: return false
        }
        return true
    }

    func windowWillClose(_ notification: Notification) {
        preview.close()
        onClosed?()
    }
}
