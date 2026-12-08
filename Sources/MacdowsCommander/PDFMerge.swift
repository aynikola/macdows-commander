import AppKit
import PDFKit
import UniformTypeIdentifiers
import MacdowsCore

/// Puts PDF files and pictures into one PDF, in the order given.
enum PDFMerge {
    static func accepts(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return ext == "pdf" || (UTType(filenameExtension: ext)?.conforms(to: .image) ?? false)
    }

    /// Returns the number of pages written. Never overwrites.
    @discardableResult
    static func merge(_ files: [URL], to target: URL) throws -> Int {
        let name = target.lastPathComponent
        guard !FileManager.default.fileExists(atPath: target.path) else { throw MCError(L10n.t("pdf.exists", name)) }
        let result = PDFDocument()
        // The sources stay open until the result is written: its pages still read from them.
        var sources: [PDFDocument] = []
        for file in files {
            let unreadable = MCError(L10n.t("pdf.cannotRead", file.lastPathComponent))
            if file.pathExtension.lowercased() == "pdf" {
                guard let document = PDFDocument(url: file), !document.isLocked, document.pageCount > 0 else { throw unreadable }
                sources.append(document)
                for index in 0..<document.pageCount {
                    guard let page = document.page(at: index)?.copy() as? PDFPage else { throw unreadable }
                    result.insert(page, at: result.pageCount)
                }
            } else {
                guard let page = picturePage(file) else { throw unreadable }
                result.insert(page, at: result.pageCount)
            }
        }
        let written = withExtendedLifetime(sources) { result.write(to: target) }
        guard written else { throw MCError(L10n.t("pdf.cannotWrite", name)) }
        return result.pageCount
    }

    /// A picture on a page of at most A4, turned the way the picture is. All its pixels are kept.
    private static func picturePage(_ file: URL) -> PDFPage? {
        guard let picture = ImageDecoder.decode(file, maxPixels: 5000)?.image, picture.size.width > 0, picture.size.height > 0,
              let still = picture.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let width = CGFloat(still.width), height = CGFloat(still.height)
        let sheet = width > height ? NSSize(width: 842, height: 595) : NSSize(width: 595, height: 842)
        let scale = min(1, min(sheet.width / width, sheet.height / height))
        return PDFPage(image: NSImage(cgImage: still, size: NSSize(width: width * scale, height: height * scale)))
    }
}

/// The list in the merge dialog: the files in page order.
final class PDFMergeList: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private(set) var files: [URL]
    let table = NSTableView()

    init(files: [URL]) {
        self.files = files
        super.init(frame: NSRect(x: 0, y: 0, width: 380, height: 210))
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.width = 360
        table.addTableColumn(column)
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 34, width: 380, height: 176))
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        addSubview(scroll)
        let buttons = NSStackView(views: [
            NSButton(title: L10n.t("pdf.up"), target: self, action: #selector(upClicked)),
            NSButton(title: L10n.t("pdf.down"), target: self, action: #selector(downClicked)),
            NSButton(title: L10n.t("pdf.add"), target: self, action: #selector(add)),
            NSButton(title: L10n.t("pdf.remove"), target: self, action: #selector(removeSelected)),
        ])
        buttons.frame = NSRect(x: 0, y: 0, width: 380, height: 28)
        addSubview(buttons)
        table.reloadData()
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    func numberOfRows(in tableView: NSTableView) -> Int { files.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let label = NSTextField(labelWithString: "\(row + 1). \(files[row].lastPathComponent)")
        label.lineBreakMode = .byTruncatingMiddle
        label.toolTip = files[row].path
        return label
    }

    @objc func upClicked() { move(by: -1) }
    @objc func downClicked() { move(by: 1) }

    private func move(by step: Int) {
        let row = table.selectedRow
        guard files.indices.contains(row), files.indices.contains(row + step) else { return }
        files.swapAt(row, row + step)
        table.reloadData()
        table.selectRowIndexes([row + step], byExtendingSelection: false)
    }

    @objc func removeSelected() {
        guard files.indices.contains(table.selectedRow) else { return }
        files.remove(at: table.selectedRow)
        table.reloadData()
    }

    @objc private func add() {
        let open = NSOpenPanel()
        open.allowsMultipleSelection = true
        open.allowedContentTypes = [.pdf, .image]
        open.directoryURL = files.first?.deletingLastPathComponent()
        guard open.runModal() == .OK else { return }
        files += open.urls
        table.reloadData()
    }
}

extension MainWindowController {
    /// Marked PDFs and pictures (or the one under the cursor, with more added in the dialog) become one PDF.
    @objc func mergePDFClicked(_ sender: Any?) {
        let panel = active
        guard !panel.source.isRemote, !panel.isInArchive else { return showToast(L10n.t("pdf.pick")) }
        let files = panel.selection.filter { !$0.isDirectory && PDFMerge.accepts($0.name) }
            .map { URL(fileURLWithPath: PathUtil.join(panel.path, $0.name)) }
        guard let first = files.first else { return showToast(L10n.t("pdf.pick")) }
        let folder = URL(fileURLWithPath: panel.path)
        let list = PDFMergeList(files: files)
        let name = NSTextField(string: first.deletingPathExtension().lastPathComponent + "-merged.pdf")
        name.frame = NSRect(x: 90, y: 0, width: 290, height: 24)
        let label = NSTextField(labelWithString: L10n.t("pdf.name"))
        label.frame = NSRect(x: 0, y: 3, width: 88, height: 18)
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 246))
        list.setFrameOrigin(NSPoint(x: 0, y: 36))
        [list, label, name].forEach { box.addSubview($0) }
        let alert = NSAlert()
        alert.messageText = L10n.t("pdf.title", String(files.count))
        alert.informativeText = L10n.t("pdf.info", folder.path)
        alert.accessoryView = box
        alert.addButton(withTitle: L10n.t("pdf.cta"))
        addCancel(to: alert)
        present(alert) { [weak self, weak panel] button in
            guard let self, let panel, button == 0, !list.files.isEmpty else { return }
            var target = name.stringValue.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "/", with: "-")
            if target.isEmpty { return }
            if (target as NSString).pathExtension.lowercased() != "pdf" { target += ".pdf" }
            let output = folder.appendingPathComponent(target), inputs = list.files
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let pages = try PDFMerge.merge(inputs, to: output)
                    DispatchQueue.main.async {
                        panel.clearMarks()
                        panel.load(path: panel.path, select: target)
                        self.showToast(L10n.t("pdf.done", target, String(pages)))
                    }
                } catch {
                    DispatchQueue.main.async { self.showError(error.localizedDescription) }
                }
            }
        }
    }
}
