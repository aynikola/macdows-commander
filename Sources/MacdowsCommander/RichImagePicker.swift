import AppKit
import MacdowsCore

/// A small file manager for choosing a picture to put in a document: folders to walk through, the pictures
/// in them with a thumbnail, and a field for an address on the web. It gives back what goes in `src`:
/// a path relative to the document, or the address.
final class ImagePicker: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    static let extensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "tif", "tiff", "heic", "avif", "ico"]

    private let source: FileSource
    private let isRemote: Bool
    private let queue: DispatchQueue
    private let documentFolder: String
    private var folder: String
    private var entries: [FileEntry] = []
    private var thumbs: [String: NSImage] = [:]
    private let table = NSTableView()
    private let pathLabel = NSTextField(labelWithString: "")
    private let address = NSTextField()
    private let message = NSTextField(labelWithString: "")
    private let insert = NSButton()
    private var sheet: NSWindow?
    private weak var parent: NSWindow?
    private var done: ((String?) -> Void)?

    init(source: FileSource?, folder: String, queue: DispatchQueue) {
        self.source = source ?? LocalSource()
        isRemote = source != nil
        self.queue = queue
        documentFolder = folder
        self.folder = folder
        super.init()
    }

    /// A path from the document's folder to a file, with ../ where it is above or beside it.
    static func relativePath(from base: String, to file: String) -> String {
        let from = base.split(separator: "/").map(String.init), to = file.split(separator: "/").map(String.init)
        var shared = 0
        while shared < from.count, shared < to.count - 1, from[shared] == to[shared] { shared += 1 }
        let parts = Array(repeating: "..", count: from.count - shared) + to[shared...]
        return parts.map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? $0 }.joined(separator: "/")
    }

    func run(on window: NSWindow, completion: @escaping (String?) -> Void) {
        parent = window
        done = completion
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 440), styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = L10n.t("picker.title")
        guard let content = panel.contentView else { return }

        let up = ImageEditUI.button("↑", tip: L10n.t("picker.up"), self, #selector(goUp))
        pathLabel.lineBreakMode = .byTruncatingHead
        pathLabel.font = AppFont.interface(12)
        let top = NSStackView(views: [up, pathLabel])
        top.spacing = 8
        top.translatesAutoresizingMaskIntoConstraints = false

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.width = 480
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 46
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(opened)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        address.placeholderString = L10n.t("picker.address")
        address.delegate = self
        address.font = AppFont.interface(12)
        message.font = AppFont.interface(11)
        message.textColor = .secondaryLabelColor
        let fromMac = ImageEditUI.button(L10n.t("picker.choose"), self, #selector(chooseOther))
        fromMac.isHidden = isRemote
        let cancel = NSButton(title: L10n.t("common.cancel"), target: self, action: #selector(cancelled))
        cancel.keyEquivalent = "\u{1b}"
        insert.title = L10n.t("picker.insert")
        insert.target = self
        insert.action = #selector(insertClicked)
        insert.keyEquivalent = "\r"
        let bottom = NSStackView(views: [fromMac, message, NSView(), cancel, insert])
        bottom.spacing = 8
        bottom.translatesAutoresizingMaskIntoConstraints = false
        address.translatesAutoresizingMaskIntoConstraints = false
        [top, scroll, address, bottom].forEach { content.addSubview($0) }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            top.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            top.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 8),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            address.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 10),
            address.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            address.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            bottom.topAnchor.constraint(equalTo: address.bottomAnchor, constant: 10),
            bottom.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            bottom.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            bottom.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
        ])
        sheet = panel
        window.beginSheet(panel)
        load()
    }

    private func finish(_ result: String?) {
        guard let sheet else { return }
        parent?.endSheet(sheet)
        sheet.orderOut(nil)
        self.sheet = nil
        let completion = done
        done = nil
        completion?(result)
    }

    @objc private func cancelled() { finish(nil) }

    private func load() {
        pathLabel.stringValue = folder
        message.stringValue = L10n.t("picker.loading")
        let path = folder, source = source
        queue.async { [weak self] in
            let list = (try? source.list(path)) ?? []
            let shown = list.filter { $0.name != "." && $0.name != ".." && !$0.name.hasPrefix(".") && ($0.isDirectory || Self.extensions.contains(($0.name as NSString).pathExtension.lowercased())) }
                .sorted { ($0.isDirectory ? 0 : 1, $0.name.lowercased()) < ($1.isDirectory ? 0 : 1, $1.name.lowercased()) }
            DispatchQueue.main.async {
                guard let self, self.folder == path else { return }
                self.entries = shown
                self.message.stringValue = shown.isEmpty ? L10n.t("picker.empty") : ""
                self.table.reloadData()
                if !shown.isEmpty { self.table.selectRowIndexes([0], byExtendingSelection: false) }
            }
        }
    }

    @objc private func goUp() {
        guard folder != "/" else { return }
        folder = PathUtil.parent(folder)
        load()
    }

    @objc private func opened() {
        guard entries.indices.contains(table.clickedRow) else { return }
        open(entries[table.clickedRow])
    }

    private func open(_ entry: FileEntry) {
        if entry.isDirectory {
            folder = PathUtil.join(folder, entry.name)
            load()
        } else {
            finish(Self.relativePath(from: documentFolder, to: PathUtil.join(folder, entry.name)))
        }
    }

    @objc private func insertClicked() {
        let typed = address.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return finish(typed) }
        guard entries.indices.contains(table.selectedRow) else { return NSSound.beep() }
        open(entries[table.selectedRow])
    }

    @objc private func chooseOther() {
        let open = NSOpenPanel()
        open.allowedContentTypes = [.image]
        open.directoryURL = URL(fileURLWithPath: folder)
        open.beginSheetModal(for: sheet ?? NSWindow()) { [weak self] response in
            guard let self, response == .OK, let url = open.url else { return }
            self.finish(Self.relativePath(from: self.documentFolder, to: url.path))
        }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = entries[row]
        let icon = NSImageView()
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant: 40).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 40).isActive = true
        let path = PathUtil.join(folder, entry.name)
        if entry.isDirectory {
            icon.image = NSWorkspace.shared.icon(for: .folder)
        } else if let known = thumbs[path] {
            icon.image = known
        } else {
            icon.image = NSWorkspace.shared.icon(for: .image)
            if !isRemote {
                DispatchQueue.global(qos: .utility).async { [weak self] in
                    guard let image = ImageDecoder.decode(URL(fileURLWithPath: path), maxPixels: 96, animated: false)?.image else { return }
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.thumbs[path] = image
                        if let current = self.entries.firstIndex(where: { PathUtil.join(self.folder, $0.name) == path }) {
                            self.table.reloadData(forRowIndexes: [current], columnIndexes: [0])
                        }
                    }
                }
            }
        }
        let name = NSTextField(labelWithString: entry.isDirectory ? entry.name + "/" : entry.name)
        name.lineBreakMode = .byTruncatingMiddle
        let detail = NSTextField(labelWithString: entry.isDirectory ? "" : Format.size(entry.size))
        detail.font = AppFont.interface(11)
        detail.textColor = .secondaryLabelColor
        let texts = NSStackView(views: [name, detail])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 1
        let row = NSStackView(views: [icon, texts])
        row.spacing = 8
        return row
    }

    func controlTextDidChange(_ notification: Notification) {
        insert.title = address.stringValue.isEmpty ? L10n.t("picker.insert") : L10n.t("picker.useAddress")
    }
}
