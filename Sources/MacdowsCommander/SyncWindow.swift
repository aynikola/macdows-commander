import AppKit
import MacdowsCore

/// Compares the folders of the two panels, here or on a server, and copies what is missing or newer.
final class SyncWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private static var open: [SyncWindowController] = []

    /// Called with the copy jobs to the right and to the left.
    var onSync: ((TransferPlan, TransferPlan) -> Void)?

    private let leftSource: FileSource
    private let rightSource: FileSource
    private let leftPath: String
    private let rightPath: String
    private let anyRemote: Bool
    private(set) var items: [SyncItem] = []
    private(set) var shown: [Int] = []
    private var comparing = false
    private var cancelled = Atomic(false)

    private let recursive = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let ignoreDates = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let showSame = NSButton(checkboxWithTitle: "=", target: nil, action: nil)
    private let showRight = NSButton(checkboxWithTitle: "→", target: nil, action: nil)
    private let showLeft = NSButton(checkboxWithTitle: "←", target: nil, action: nil)
    private let showUnsure = NSButton(checkboxWithTitle: "≠", target: nil, action: nil)
    private let compareButton = NSButton()
    private let syncButton = NSButton()
    private let table = NSTableView()
    private let status = NSTextField(labelWithString: "")
    private let spinner = NSProgressIndicator()

    init(left: PanelController, right: PanelController) {
        leftSource = left.source
        rightSource = right.source
        leftPath = left.path
        rightPath = right.path
        anyRemote = left.source.isRemote || right.source.isRemote
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 960, height: 600), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = L10n.t("sync.title")
        window.minSize = NSSize(width: 720, height: 360)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        build(leftTitle: (left.site.map { $0.name + ": " } ?? "") + left.path, rightTitle: (right.site.map { $0.name + ": " } ?? "") + right.path)
        window.center()
        Self.open.append(self)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    // MARK: Layout

    private enum Column: String, CaseIterable {
        case name, leftSize, leftDate, action, rightSize, rightDate
    }

    private func build(leftTitle: String, rightTitle: String) {
        guard let content = window?.contentView else { return }
        let paths = NSTextField(labelWithString: "\(leftTitle)   ⇄   \(rightTitle)")
        paths.font = AppFont.interface(12, bold: true)
        paths.lineBreakMode = .byTruncatingMiddle
        paths.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        recursive.title = L10n.t("sync.recursive")
        recursive.state = .on
        ignoreDates.title = L10n.t("sync.ignoreDates")
        ignoreDates.toolTip = L10n.t("sync.ignoreDatesTip")
        for box in [showSame, showRight, showLeft, showUnsure] {
            box.state = box === showSame ? .off : .on
            box.target = self
            box.action = #selector(filterChanged)
        }
        showSame.toolTip = L10n.t("sync.showSame")
        showRight.toolTip = L10n.t("sync.showRight")
        showLeft.toolTip = L10n.t("sync.showLeft")
        showUnsure.toolTip = L10n.t("sync.showUnsure")
        compareButton.title = L10n.t("sync.compare")
        compareButton.bezelStyle = .rounded
        compareButton.target = self
        compareButton.action = #selector(compare)
        syncButton.title = L10n.t("sync.start")
        syncButton.bezelStyle = .rounded
        syncButton.target = self
        syncButton.action = #selector(startSync)
        syncButton.isEnabled = false
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        let options = NSStackView(views: [recursive, ignoreDates, NSView(), NSTextField(labelWithString: L10n.t("sync.show")), showSame, showRight, showLeft, showUnsure, spinner, compareButton])
        options.spacing = 10

        let titles: [Column: String] = [.name: L10n.t("column.name"), .leftSize: L10n.t("sync.leftSize"), .leftDate: L10n.t("sync.leftDate"), .action: "", .rightSize: L10n.t("sync.rightSize"), .rightDate: L10n.t("sync.rightDate")]
        let widths: [Column: CGFloat] = [.name: 330, .leftSize: 80, .leftDate: 130, .action: 36, .rightSize: 80, .rightDate: 130]
        for column in Column.allCases {
            let item = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.rawValue))
            item.title = titles[column] ?? ""
            item.width = widths[column] ?? 80
            if column == .action { item.minWidth = 36; item.maxWidth = 36 }
            table.addTableColumn(item)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = AppFont.rowHeight
        table.target = self
        table.action = #selector(rowClicked)
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let hint = NSTextField(labelWithString: L10n.t("sync.hint"))
        hint.font = AppFont.interface(11)
        hint.textColor = .secondaryLabelColor
        let bottom = NSStackView(views: [status, NSView(), hint, syncButton])
        bottom.spacing = 10

        let stack = NSStackView(views: [paths, options, scroll, bottom])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            paths.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor, constant: -28),
            options.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28),
            bottom.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -28),
        ])
        status.stringValue = L10n.t("sync.ready")
        // Comparing big trees takes a while, so it starts on the button, as in Windows Commander.
        window?.initialFirstResponder = compareButton
        compareButton.keyEquivalent = "\r"
    }

    func windowWillClose(_ notification: Notification) {
        cancelled.value = true
        Self.open.removeAll { $0 === self }
    }

    // MARK: Compare

    @objc private func compare() {
        guard !comparing else {
            cancelled.value = true
            return
        }
        comparing = true
        cancelled = Atomic(false)
        let stop = cancelled
        compareButton.title = L10n.t("sync.stop")
        syncButton.isEnabled = false
        spinner.startAnimation(nil)
        status.stringValue = L10n.t("sync.comparing")
        let deep = recursive.state == .on, noDates = ignoreDates.state == .on
        // Servers often give times only to the minute.
        let tolerance: TimeInterval = anyRemote ? 61 : 2
        let (left, right, leftPath, rightPath) = (leftSource, rightSource, self.leftPath, self.rightPath)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try FolderSync.compare(left: left, leftPath: leftPath, right: right, rightPath: rightPath, recursive: deep, ignoreDates: noDates, tolerance: tolerance, isCancelled: { stop.value }) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.comparing = false
                self.spinner.stopAnimation(nil)
                self.compareButton.title = L10n.t("sync.compare")
                switch result {
                case .success(let items):
                    self.items = items
                    self.filterChanged()
                case .failure(let error):
                    if (error as? MCError)?.isCancelled == true {
                        self.status.stringValue = L10n.t("sync.stopped")
                    } else {
                        self.status.stringValue = error.localizedDescription
                    }
                }
            }
        }
    }

    @objc private func filterChanged() {
        let wanted: [SyncItem.Action: Bool] = [.same: showSame.state == .on, .toRight: showRight.state == .on, .toLeft: showLeft.state == .on, .unsure: showUnsure.state == .on, .skip: true]
        shown = items.indices.filter { wanted[items[$0].action] ?? true }
        table.reloadData()
        updateSummary()
    }

    private func updateSummary() {
        let count = { (action: SyncItem.Action) in self.items.filter { $0.action == action && !$0.isDirectory }.count }
        let bytes = { (action: SyncItem.Action, right: Bool) in self.items.filter { $0.action == action }.reduce(Int64(0)) { $0 + ((right ? $1.left : $1.right)?.size ?? 0) } }
        status.stringValue = L10n.t("sync.summary", String(count(.toRight)), Format.size(bytes(.toRight, true)), String(count(.toLeft)), Format.size(bytes(.toLeft, false)), String(count(.same)), String(count(.unsure)))
        syncButton.isEnabled = items.contains { $0.action == .toRight || $0.action == .toLeft }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { shown.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let id = tableColumn?.identifier.rawValue, let column = Column(rawValue: id), shown.indices.contains(row) else { return nil }
        let item = items[shown[row]]
        let text: String
        switch column {
        case .name: text = (item.isDirectory ? "📁 " : "") + item.relative
        case .leftSize: text = item.left.map { $0.isDirectory ? "<DIR>" : Format.size($0.size) } ?? ""
        case .leftDate: text = item.left.map { Format.date($0.date) } ?? ""
        case .rightSize: text = item.right.map { $0.isDirectory ? "<DIR>" : Format.size($0.size) } ?? ""
        case .rightDate: text = item.right.map { Format.date($0.date) } ?? ""
        case .action: text = Self.symbol(item.action)
        }
        let field = NSTextField(labelWithString: text)
        field.lineBreakMode = .byTruncatingMiddle
        field.font = column == .name ? AppFont.interface(AppFont.size) : AppFont.digits
        if [.leftSize, .rightSize].contains(column) { field.alignment = .right }
        if column == .action {
            field.alignment = .center
            field.font = AppFont.interface(AppFont.size + 2, bold: true)
            field.textColor = Self.color(item.action)
            field.toolTip = L10n.t("sync.clickToChange")
        }
        return field
    }

    static func symbol(_ action: SyncItem.Action) -> String {
        switch action {
        case .same: return "="
        case .toRight: return "→"
        case .toLeft: return "←"
        case .unsure: return "≠"
        case .skip: return "–"
        }
    }

    private static func color(_ action: SyncItem.Action) -> NSColor {
        switch action {
        case .same: return .secondaryLabelColor
        case .toRight, .toLeft: return .systemGreen
        case .unsure: return .systemRed
        case .skip: return .tertiaryLabelColor
        }
    }

    /// A click on the arrow turns a file's direction: →, ←, left out. Folders follow their files.
    @objc private func rowClicked() {
        let row = table.clickedRow, column = table.clickedColumn
        guard shown.indices.contains(row), column >= 0, table.tableColumns[column].identifier.rawValue == Column.action.rawValue else { return }
        let index = shown[row]
        var item = items[index]
        guard !item.isDirectory, item.action != .same else { return }
        let hasLeft = item.left != nil && item.left?.isDirectory == false
        let hasRight = item.right != nil && item.right?.isDirectory == false
        var cycle: [SyncItem.Action] = []
        if hasLeft { cycle.append(.toRight) }
        if hasRight { cycle.append(.toLeft) }
        cycle.append(.skip)
        let position = cycle.firstIndex(of: item.action) ?? -1
        item.action = cycle[(position + 1) % cycle.count]
        items[index] = item
        // A folder that is only on one side is made when one of its files goes across.
        refreshFolders()
        table.reloadData()
        updateSummary()
    }

    private func refreshFolders() {
        for (index, item) in items.enumerated() where item.isDirectory {
            let prefix = item.relative + "/"
            let direction: SyncItem.Action = item.left != nil ? .toRight : .toLeft
            let used = items.contains { !$0.isDirectory && $0.relative.hasPrefix(prefix) && $0.action == direction }
            items[index].action = used ? direction : .skip
        }
    }

    // MARK: Sync

    @objc private func startSync() {
        guard let window else { return }
        let toRight = FolderSync.plan(items, toRight: true, leftPath: leftPath, rightPath: rightPath)
        let toLeft = FolderSync.plan(items, toRight: false, leftPath: leftPath, rightPath: rightPath)
        let alert = NSAlert()
        alert.messageText = L10n.t("sync.confirmTitle")
        alert.informativeText = L10n.t("sync.confirmText", String(toRight.files.count), String(toLeft.files.count))
        alert.addButton(withTitle: L10n.t("sync.start"))
        alert.addButton(withTitle: L10n.t("common.cancel")).keyEquivalent = "\u{1b}"
        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self, response == .alertFirstButtonReturn else { return }
            self.onSync?(toRight, toLeft)
            self.status.stringValue = L10n.t("sync.started")
            self.syncButton.isEnabled = false
        }
    }
}
