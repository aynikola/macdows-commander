import AppKit
import MacdowsCore

/// A text field for one cell. It shows the formula while it is edited, and the result otherwise.
private final class CellField: NSTextField {
    var row = 0
    var column = 0
    var raw: (() -> String)?
    var onFocus: ((Int, Int) -> Void)?

    override func becomeFirstResponder() -> Bool {
        if let raw { stringValue = raw() }
        onFocus?(row, column)
        return super.becomeFirstResponder()
    }
}

/// F4 on an .xlsx file: a plain grid for the values and formulas of its first sheet, like a very small Excel.
final class SheetEditorController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, DocumentWindow {
    private(set) var sheet: Sheet
    private var url: URL
    private let table = NSTableView()
    private let formulaBar = NSTextField()
    private let cellName = NSTextField(labelWithString: "A1")
    private var selected = (row: 0, column: 0)
    private var rowCount: Int
    private var columnCount: Int
    private var warned = false
    private(set) var isDirty = false
    var onSaved: (() -> Void)?
    var onClosed: (() -> Void)?
    var onMessage: ((String) -> Void)?

    static func isSheet(_ name: String) -> Bool { (name as NSString).pathExtension.lowercased() == "xlsx" }

    init(url: URL, sheet: Sheet, title: String) {
        self.url = url
        self.sheet = sheet
        rowCount = max(sheet.rows.count + 25, 60)
        columnCount = max(sheet.columnCount + 3, 26)
        let window = KeyFirstWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 680), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = title
        Theme.apply(to: window)
        window.center()
        super.init(window: window)
        window.delegate = self
        window.onKey = { [weak self] in self?.handleKey($0) ?? false }
        build(in: window)
        OpenDocuments.add(self)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    private func build(in window: NSWindow) {
        guard let content = window.contentView else { return }
        let buttons: [NSView] = [
            ImageEditUI.button(L10n.t("edit.save"), tip: "⌘S", self, #selector(saveClicked)),
            ImageEditUI.button(L10n.t("edit.saveAs"), tip: "⌘⇧S", self, #selector(saveAsClicked)),
            ImageEditUI.button("🖨", tip: L10n.t("print.button") + " ⌘P", self, #selector(printClicked)),
            ImageEditUI.button(L10n.t("sheet.addRow"), self, #selector(addRow)),
            ImageEditUI.button(L10n.t("sheet.addColumn"), self, #selector(addColumn)),
            ImageEditUI.button(L10n.t("sheet.deleteRow"), self, #selector(deleteRow)),
            ImageEditUI.button(L10n.t("sheet.deleteColumn"), self, #selector(deleteColumn)),
            NSView(),
        ]
        let toolbar = NSStackView(views: buttons)
        toolbar.spacing = 4
        toolbar.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 4, right: 8)
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        cellName.font = AppFont.mono
        cellName.alignment = .center
        cellName.widthAnchor.constraint(equalToConstant: 56).isActive = true
        formulaBar.font = AppFont.mono
        formulaBar.placeholderString = L10n.t("sheet.formulaHint")
        formulaBar.delegate = self
        formulaBar.target = self
        formulaBar.action = #selector(formulaEntered)
        let bar = NSStackView(views: [cellName, NSTextField(labelWithString: "fx"), formulaBar])
        bar.spacing = 6
        bar.edgeInsets = NSEdgeInsets(top: 2, left: 8, bottom: 6, right: 8)
        bar.translatesAutoresizingMaskIntoConstraints = false

        rebuildColumns()
        table.dataSource = self
        table.delegate = self
        table.rowHeight = 22
        table.usesAlternatingRowBackgroundColors = true
        table.gridStyleMask = [.solidVerticalGridLineMask, .solidHorizontalGridLineMask]
        table.allowsColumnReordering = false
        table.allowsColumnSelection = false
        table.columnAutoresizingStyle = .noColumnAutoresizing
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        [toolbar, bar, scroll].forEach { content.addSubview($0) }
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: content.topAnchor),
            toolbar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            toolbar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bar.topAnchor.constraint(equalTo: toolbar.bottomAnchor),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
    }

    private func rebuildColumns() {
        table.tableColumns.forEach { table.removeTableColumn($0) }
        let numbers = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("#"))
        numbers.title = ""
        numbers.width = 46
        numbers.minWidth = 46
        numbers.maxWidth = 46
        table.addTableColumn(numbers)
        for c in 0..<columnCount {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c\(c)"))
            column.title = Sheet.columnName(c)
            column.width = 96
            column.minWidth = 40
            column.headerCell.alignment = .center
            table.addTableColumn(column)
        }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rowCount }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue else { return nil }
        if id == "#" {
            let label = NSTextField(labelWithString: String(row + 1))
            label.alignment = .center
            label.textColor = .secondaryLabelColor
            label.font = AppFont.interface(11)
            return label
        }
        guard let column = Int(id.dropFirst()) else { return nil }
        let field = CellField()
        field.row = row
        field.column = column
        field.isEditable = true
        field.isBordered = false
        field.drawsBackground = false
        field.font = AppFont.interface(AppFont.size)
        field.lineBreakMode = .byTruncatingTail
        field.cell?.usesSingleLineMode = true
        field.delegate = self
        field.raw = { [weak self] in self?.sheet.text(row, column) ?? "" }
        field.onFocus = { [weak self] r, c in self?.focus(r, c) }
        let shown = sheet.shown(row, column)
        field.stringValue = shown
        field.alignment = Double(shown.replacingOccurrences(of: ",", with: ".")) != nil ? .right : .left
        return field
    }

    private func focus(_ row: Int, _ column: Int) {
        selected = (row, column)
        cellName.stringValue = Sheet.columnName(column) + String(row + 1)
        formulaBar.stringValue = sheet.text(row, column)
    }

    private func edit(_ row: Int, _ column: Int, _ text: String) {
        guard text != sheet.text(row, column) else { return }
        sheet.set(text, row: row, column: column)
        if !isDirty {
            isDirty = true
            window?.isDocumentEdited = true
        }
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? CellField else { return }
        edit(field.row, field.column, field.stringValue)
        // Other cells may count on this one.
        let (row, column) = (field.row, field.column)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.table.reloadData()
            self.formulaBar.stringValue = self.sheet.text(row, column)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let field = control as? CellField else { return false }
        var target: (Int, Int)?
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): target = (field.row + 1, field.column)
        case #selector(NSResponder.insertTab(_:)): target = (field.row, field.column + 1)
        case #selector(NSResponder.insertBacktab(_:)): target = (field.row, max(0, field.column - 1))
        default: return false
        }
        guard let (row, column) = target else { return false }
        edit(field.row, field.column, textView.string)
        if row >= rowCount { rowCount = row + 1 }
        if column >= columnCount {
            columnCount = column + 1
            rebuildColumns()
        }
        table.reloadData()
        DispatchQueue.main.async { [weak self] in self?.focusCell(row, column) }
        return true
    }

    private func focusCell(_ row: Int, _ column: Int) {
        table.scrollRowToVisible(row)
        table.scrollColumnToVisible(column + 1)
        guard let field = table.view(atColumn: column + 1, row: row, makeIfNecessary: true) as? CellField else { return }
        window?.makeFirstResponder(field)
    }

    @objc private func formulaEntered() {
        edit(selected.row, selected.column, formulaBar.stringValue)
        table.reloadData()
        focusCell(selected.row, selected.column)
    }

    // MARK: Rows and columns

    @objc private func addRow() {
        sheet.rows.insert([], at: min(selected.row + 1, sheet.rows.count))
        rowCount += 1
        changed()
    }

    @objc private func addColumn() {
        for index in sheet.rows.indices where sheet.rows[index].count > selected.column + 1 { sheet.rows[index].insert("", at: selected.column + 1) }
        columnCount += 1
        rebuildColumns()
        changed()
    }

    @objc private func deleteRow() {
        guard sheet.rows.indices.contains(selected.row) else { return }
        sheet.rows.remove(at: selected.row)
        changed()
    }

    @objc private func deleteColumn() {
        for index in sheet.rows.indices where sheet.rows[index].indices.contains(selected.column) { sheet.rows[index].remove(at: selected.column) }
        changed()
    }

    private func changed() {
        sheet.cached = [:]
        isDirty = true
        window?.isDocumentEdited = true
        table.reloadData()
    }

    // MARK: Saving

    private func commitEditing() {
        window?.makeFirstResponder(table)
    }

    @objc private func saveClicked() { save() }

    func save(completion: ((Bool) -> Void)? = nil) {
        commitEditing()
        guard url.pathExtension.lowercased() == "xlsx", !warned else { return write(to: url, completion) }
        let alert = NSAlert()
        alert.messageText = L10n.t("sheet.warnTitle")
        alert.informativeText = L10n.t("sheet.warnText")
        alert.addButton(withTitle: L10n.t("edit.save"))
        alert.addButton(withTitle: L10n.t("edit.saveAs"))
        alert.addButton(withTitle: L10n.t("common.cancel")).keyEquivalent = "\u{1b}"
        guard let window else { return write(to: url, completion) }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self else { return }
            switch response {
            case .alertFirstButtonReturn:
                self.warned = true
                self.write(to: self.url, completion)
            case .alertSecondButtonReturn: self.saveAs(completion: completion)
            default: completion?(false)
            }
        }
    }

    @objc private func saveAsClicked() { saveAs() }

    func saveAs(completion: ((Bool) -> Void)? = nil) {
        commitEditing()
        guard let window else { return }
        let panel = NSSavePanel()
        panel.directoryURL = url.deletingLastPathComponent()
        panel.nameFieldStringValue = url.lastPathComponent
        panel.allowedContentTypes = [.init(filenameExtension: "xlsx"), .init(filenameExtension: "csv"), .init(filenameExtension: "tsv")].compactMap { $0 }
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .OK, let chosen = panel.url else { return completion?(false) ?? () }
            self.url = chosen
            self.warned = true
            self.write(to: chosen, completion)
        }
    }

    private func write(to target: URL, _ completion: ((Bool) -> Void)?) {
        do {
            switch target.pathExtension.lowercased() {
            case "csv": try SheetFile.csv(sheet).write(to: target, atomically: true, encoding: .utf8)
            case "tsv": try SheetFile.csv(sheet, separator: "\t").write(to: target, atomically: true, encoding: .utf8)
            default: try SheetFile.writeXlsx(sheet, to: target)
            }
            isDirty = false
            window?.isDocumentEdited = false
            window?.title = target.lastPathComponent
            onSaved?()
            onMessage?(L10n.t("export.done", target.lastPathComponent))
            completion?(true)
        } catch {
            let alert = NSAlert(error: error)
            if let window { alert.beginSheetModal(for: window) { _ in } } else { alert.runModal() }
            completion?(false)
        }
    }

    @objc private func printClicked() {
        commitEditing()
        let shown = Sheet(rows: sheet.rows.indices.map { r in (0..<sheet.rows[r].count).map { sheet.shown(r, $0) } })
        Printing.plain(SheetFile.csv(shown, separator: "\t"), title: window?.title ?? "", window: window)
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard flags.contains(.command) || flags.contains(.control), !flags.contains(.option),
              let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        switch key {
        case "s": flags.contains(.shift) ? saveAs() : save()
        case "p": printClicked()
        default: return false
        }
        return true
    }

    // MARK: Closing

    func askToDiscard(_ answer: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = L10n.t("image.unsavedTitle", url.lastPathComponent)
        alert.informativeText = L10n.t("image.unsavedText")
        alert.addButton(withTitle: L10n.t("image.discard"))
        alert.addButton(withTitle: L10n.t("common.cancel"))
        alert.buttons[0].hasDestructiveAction = true
        guard let window else { return answer(alert.runModal() == .alertFirstButtonReturn) }
        window.makeKeyAndOrderFront(nil)
        alert.beginSheetModal(for: window) { answer($0 == .alertFirstButtonReturn) }
    }

    func markClean() { isDirty = false }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard isDirty else { return true }
        askToDiscard { [weak self] fine in
            guard fine, let self else { return }
            self.markClean()
            self.window?.close()
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        OpenDocuments.remove(self)
        onClosed?()
    }
}
