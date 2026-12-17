import AppKit
import UniformTypeIdentifiers
import MacdowsCore

final class PanelTableView: NSTableView {
    var onKey: ((NSEvent) -> Bool)?
    var onFocusChange: (() -> Void)?
    var onCommandClick: ((Int) -> Void)?
    var onRightClick: ((Int) -> Void)?
    var onShiftClick: ((Int) -> Void)?
    var onSelectAll: (() -> Void)?
    /// A second, slower click on the row under the cursor: rename it, as in Finder.
    var onSlowClick: ((Int) -> Void)?
    private var slowClick: DispatchWorkItem?

    func cancelSlowClick() {
        slowClick?.cancel()
        slowClick = nil
    }

    /// ⌘A from the menu arrives here.
    override func selectAll(_ sender: Any?) { onSelectAll?() }

    /// False keeps the muted color, for the panel without the keyboard.
    var isActivePanel = false

    /// The selection is painted here because cells, left to themselves, draw a grey one over it.
    override func drawBackground(inClipRect clipRect: NSRect) {
        super.drawBackground(inClipRect: clipRect)
        (isActivePanel ? Theme.accent : Theme.selectionMuted).setFill()
        for row in selectedRowIndexes where rect(ofRow: row).intersects(clipRect) {
            rect(ofRow: row).fill()
        }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { onFocusChange?() }
        return accepted
    }

    override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { onFocusChange?() }
        return accepted
    }

    /// Right click marks like Ins, as in Windows Commander.
    override func rightMouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let clicked = row(at: convert(event.locationInWindow, from: nil))
        if clicked >= 0 { onRightClick?(clicked) }
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) {
            rightMouseDown(with: event)
            return
        }
        if event.modifierFlags.contains(.shift) {
            window?.makeFirstResponder(self)
            let clicked = row(at: convert(event.locationInWindow, from: nil))
            if clicked >= 0 { onShiftClick?(clicked) }
            return
        }
        if event.modifierFlags.contains(.command) {
            window?.makeFirstResponder(self)
            let clicked = row(at: convert(event.locationInWindow, from: nil))
            if clicked >= 0 { onCommandClick?(clicked) }
            return
        }
        let clicked = row(at: convert(event.locationInWindow, from: nil))
        let column = self.column(at: convert(event.locationInWindow, from: nil))
        // Only a click on the name of the row that was already under the cursor, in the panel that had the keyboard.
        let wasCursor = event.clickCount == 1 && clicked >= 0 && clicked == selectedRow && window?.firstResponder === self
            && column >= 0 && tableColumns[column].identifier.rawValue == "name"
        cancelSlowClick()
        super.mouseDown(with: event)
        guard wasCursor else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.selectedRow == clicked, self.editedRow < 0 else { return }
            self.onSlowClick?(clicked)
        }
        slowClick = work
        DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval + 0.05, execute: work)
    }

    var onEditEnded: (() -> Void)?

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        // A cell-based table moves on to the next row after Return; renaming stops at one name.
        if editedRow >= 0 { abortEditing() }
        onEditEnded?()
    }

    override func cancelOperation(_ sender: Any?) {
        if editedRow >= 0 {
            abortEditing()
            onEditEnded?()
            return
        }
        super.cancelOperation(sender)
    }

    override func keyDown(with event: NSEvent) {
        cancelSlowClick()
        if onKey?(event) == true { return }
        super.keyDown(with: event)
    }
}

/// The name, with a dot for each colored Finder tag after it, as in Finder.
final class TaggedNameCell: NSTextFieldCell {
    /// One bit per Finder label number (1 to 7). A plain number on purpose: AppKit copies a cell byte for byte,
    /// and a Swift array or object stored here would then be released once too often and crash the app.
    var tagBits: UInt8 = 0

    private static let dot: CGFloat = 8
    private static let overlap: CGFloat = 3

    private var tagColors: [NSColor] {
        let palette = NSWorkspace.shared.fileLabelColors
        return (1..<8).filter { tagBits & (1 << UInt8($0)) != 0 && $0 < palette.count }.map { palette[$0] }
    }

    static func bits(for tags: [FileTag]) -> UInt8 {
        tags.reduce(0) { $1.color > 0 && $1.color < 8 ? $0 | (1 << UInt8($1.color)) : $0 }
    }

    private var dotsWidth: CGFloat {
        let count = tagColors.count
        return count == 0 ? 0 : CGFloat(count) * (Self.dot - Self.overlap) + Self.overlap + 6
    }

    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        let tagColors = self.tagColors
        guard !tagColors.isEmpty else { return super.drawInterior(withFrame: cellFrame, in: controlView) }
        var textFrame = cellFrame
        let textWidth = min(cellSize(forBounds: cellFrame).width, cellFrame.width - dotsWidth)
        textFrame.size.width = max(0, textWidth)
        super.drawInterior(withFrame: textFrame, in: controlView)
        var x = textFrame.maxX + 4
        let y = cellFrame.midY - Self.dot / 2
        for color in tagColors {
            let circle = NSBezierPath(ovalIn: NSRect(x: x, y: y, width: Self.dot, height: Self.dot))
            color.setFill()
            circle.fill()
            // A thin ring keeps the dot visible on the selection color and on a background of the same color.
            Theme.background.setStroke()
            circle.lineWidth = 1
            circle.stroke()
            x += Self.dot - Self.overlap
        }
    }
}

/// Column titles on the cream surface instead of the system's white.
private final class ThemedHeaderCell: NSTableHeaderCell {
    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        Theme.surface.setFill()
        cellFrame.fill()
        Theme.border.setFill()
        NSRect(x: cellFrame.minX, y: cellFrame.maxY - 1, width: cellFrame.width, height: 1).fill()
        NSRect(x: cellFrame.maxX - 1, y: cellFrame.minY + 4, width: 1, height: cellFrame.height - 8).fill()
        // One centered line: the system's header drawing would wrap long titles when given the whole cell.
        let lineHeight = ceil(NSLayoutManager().defaultLineHeight(for: font ?? .systemFont(ofSize: 11)))
        var line = cellFrame
        line.origin.y += (cellFrame.height - lineHeight) / 2
        line.size.height = lineHeight
        drawInterior(withFrame: line, in: controlView)
    }
}

final class PanelController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private enum Column: String { case icon, name, size, date, permissions, owner }

    let table = PanelTableView()
    let view = NSView()
    let siteButton = NSButton()
    var onActivate: (() -> Void)?
    var onChromeChange: (() -> Void)?
    var onOpen: ((FileEntry) -> Void)?
    var onError: ((String) -> Void)?
    var onPathChange: (() -> Void)?
    var onCursorChange: (() -> Void)?
    /// Marks were added or removed, so anything built from the selection needs a fresh look.
    var onMarksChange: (() -> Void)?
    /// A name typed in place after the slow second click.
    var onInlineRename: ((FileEntry, String) -> Void)?
    private var renaming: FileEntry?
    private let watcher = FolderWatcher()

    private(set) var source: FileSource = LocalSource()
    private(set) var site: Site?
    private(set) var path: String
    private(set) var rows: [FileEntry] = []
    private(set) var marked = Set<String>()
    private var all: [FileEntry] = []
    private var computedSizes: [String: Int64] = [:]
    private var loadToken = 0
    private let queue = DispatchQueue(label: "macdows.panel", qos: .userInitiated)
    private var sortKey = "name"
    private var ascending = true

    private let header = NSView()
    private let tabBar = NSStackView()
    private lazy var tabBarHeight = tabBar.heightAnchor.constraint(equalToConstant: 0)
    private let badge = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private var isLoading = false
    private var isFitting = false

    var showHidden = true { didSet { rebuild(keeping: cursorEntry?.name) } }
    var showAttributes: Bool { didSet { applyAttributeColumns() } }

    init(path: String, showAttributes: Bool) {
        self.path = path
        self.showAttributes = showAttributes
        super.init()
        buildViews()
    }

    var isActive: Bool { table.window?.firstResponder === table }

    var cursorEntry: FileEntry? {
        let row = table.selectedRow
        return row >= 0 && row < rows.count ? rows[row] : nil
    }

    /// Marked items, or the item under the cursor when nothing is marked.
    var selection: [FileEntry] {
        let picked = rows.filter { marked.contains($0.name) }
        if !picked.isEmpty { return picked }
        if let cursor = cursorEntry, cursor.name != ".." { return [cursor] }
        return []
    }

    var badgeTitle: String {
        if isInArchive { return L10n.t("panel.archive") }
        return site?.proto.badge ?? L10n.t("panel.local")
    }

    /// Where ".." goes from the top of an archive. Archives inside archives chain through `previous`.
    private final class ArchiveReturn {
        let source: FileSource
        let site: Site?
        let path: String
        let name: String
        let previous: ArchiveReturn?
        init(source: FileSource, site: Site?, path: String, name: String, previous: ArchiveReturn?) {
            self.source = source
            self.site = site
            self.path = path
            self.name = name
            self.previous = previous
        }
    }

    private var archiveReturn: ArchiveReturn?
    var isInArchive: Bool { archiveReturn != nil }

    // MARK: Views

    private func buildViews() {
        view.translatesAutoresizingMaskIntoConstraints = false
        view.wantsLayer = true
        view.layer?.cornerRadius = 6
        view.layer?.borderWidth = 2

        header.translatesAutoresizingMaskIntoConstraints = false
        header.wantsLayer = true

        badge.font = AppFont.interface(11, bold: true)
        pathLabel.font = AppFont.interface(AppFont.size - 1)
        pathLabel.lineBreakMode = .byTruncatingHead
        pathLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        siteButton.bezelStyle = .rounded
        siteButton.controlSize = .small
        siteButton.refusesFirstResponder = true
        siteButton.setContentCompressionResistancePriority(.required, for: .horizontal)

        let headerStack = NSStackView(views: [badge, pathLabel, siteButton])
        headerStack.orientation = .horizontal
        headerStack.spacing = 8
        headerStack.translatesAutoresizingMaskIntoConstraints = false
        pathLabel.setContentHuggingPriority(.init(1), for: .horizontal)
        header.addSubview(headerStack)

        table.style = .plain
        table.rowHeight = AppFont.rowHeight
        // jumpToName replaces it: the built-in one reads a repeated letter as "aa" instead of moving on.
        table.allowsTypeSelect = false
        table.intercellSpacing = NSSize(width: 6, height: 1)
        table.gridStyleMask = []
        table.focusRingType = .none
        table.allowsMultipleSelection = false
        table.allowsEmptySelection = false
        table.allowsColumnReordering = false
        table.dataSource = self
        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        table.setDraggingSourceOperationMask([.copy], forLocal: false)
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(doubleClicked)
        table.onFocusChange = { [weak self] in self?.onActivate?() }
        table.onCommandClick = { [weak self] row in self?.toggleMark(at: row, advance: false) }
        table.onShiftClick = { [weak self] row in self?.markRange(to: row) }
        table.onSelectAll = { [weak self] in self?.markAll() }
        table.onRightClick = { [weak self] row in
            self?.moveCursor(to: row)
            self?.toggleMark(at: row, advance: false)
        }

        addColumn(.icon, width: 18, resizable: false)
        addColumn(.name, width: 240, resizable: true, sortKey: "name")
        addColumn(.size, width: 78, resizable: true, sortKey: "size", right: true, mono: true)
        addColumn(.date, width: 124, resizable: true, sortKey: "date", mono: true)
        addColumn(.permissions, width: 84, resizable: true, mono: true)
        addColumn(.owner, width: 70, resizable: true)
        fitColumnsToFont()
        table.sortDescriptors = [NSSortDescriptor(key: "name", ascending: true)]
        applyAttributeColumns()
        relabelColumns()

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        table.backgroundColor = Theme.background
        table.selectionHighlightStyle = .none
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(fontChanged), name: .appFontChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(themeChanged), name: .themeChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(scrollAreaResized), name: NSView.frameDidChangeNotification, object: scroll.contentView)

        status.font = AppFont.interface(12)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        status.translatesAutoresizingMaskIntoConstraints = false

        tabBar.orientation = .horizontal
        tabBar.spacing = 3
        tabBar.alignment = .centerY
        tabBar.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        tabBar.translatesAutoresizingMaskIntoConstraints = false
        tabBar.isHidden = true
        view.addSubview(tabBar)
        view.addSubview(header)
        view.addSubview(scroll)
        view.addSubview(status)
        NSLayoutConstraint.activate([
            tabBar.topAnchor.constraint(equalTo: view.topAnchor, constant: 2),
            tabBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
            tabBar.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -2),
            tabBarHeight,
            header.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -2),
            header.heightAnchor.constraint(equalToConstant: 32),
            headerStack.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            headerStack.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 10),
            headerStack.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -6),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 2),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -2),
            scroll.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -4),
            status.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            status.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            status.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -5),
        ])
        refreshChrome()
    }

    private func addColumn(_ column: Column, width: CGFloat, resizable: Bool, sortKey: String? = nil, right: Bool = false, mono: Bool = false) {
        let item = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column.rawValue))
        let header = ThemedHeaderCell(textCell: "")
        header.font = item.headerCell.font
        header.alignment = right ? .right : .left
        header.textColor = Theme.text
        header.wraps = false
        header.lineBreakMode = .byTruncatingTail
        item.headerCell = header
        item.width = width
        if !resizable {
            item.minWidth = width
            item.maxWidth = width
            item.resizingMask = []
            let cell = NSImageCell()
            cell.imageScaling = .scaleProportionallyDown
            item.dataCell = cell
        } else {
            item.minWidth = 40
            item.resizingMask = column == .name ? [.autoresizingMask, .userResizingMask] : [.userResizingMask]
            let cell = column == .name ? TaggedNameCell() : NSTextFieldCell()
            cell.lineBreakMode = column == .name ? .byTruncatingMiddle : .byTruncatingTail
            cell.alignment = right ? .right : .left
            cell.font = mono ? AppFont.digits : AppFont.list()
            cell.isEditable = column == .name
            item.dataCell = cell
        }
        if let sortKey { item.sortDescriptorPrototype = NSSortDescriptor(key: sortKey, ascending: true) }
        // Only the name can be typed in, and only after the slow second click: shouldEdit says no otherwise,
        // so double clicks still open the file.
        item.isEditable = column == .name
        table.addTableColumn(item)
        table.columnAutoresizingStyle = .noColumnAutoresizing
    }

    /// The name column takes whatever width the other columns leave.
    private func fitColumns() {
        guard !isFitting, let width = table.enclosingScrollView?.contentView.bounds.width, width > 0 else { return }
        isFitting = true
        defer { isFitting = false }
        var others: CGFloat = 0
        var nameColumn: NSTableColumn?
        var visible: CGFloat = 0
        for column in table.tableColumns where !column.isHidden {
            visible += 1
            if column.identifier.rawValue == Column.name.rawValue { nameColumn = column } else { others += column.width }
        }
        nameColumn?.width = max(80, width - others - visible * table.intercellSpacing.width - 2)
    }

    func tableViewColumnDidResize(_ notification: Notification) { fitColumns() }

    @objc private func scrollAreaResized() { fitColumns() }

    private func relabelColumns() {
        let titles: [Column: String] = [.icon: "", .name: L10n.t("column.name"), .size: L10n.t("column.size"), .date: L10n.t("column.date"), .permissions: L10n.t("column.permissions"), .owner: L10n.t("column.owner")]
        for column in table.tableColumns {
            if let kind = Column(rawValue: column.identifier.rawValue) { column.title = titles[kind] ?? "" }
        }
    }

    private func applyAttributeColumns() {
        for column in table.tableColumns where column.identifier.rawValue == Column.permissions.rawValue || column.identifier.rawValue == Column.owner.rawValue {
            column.isHidden = !showAttributes
        }
        fitColumns()
    }

    /// Wider fonts must not cut dates and sizes short.
    private func fitColumnsToFont() {
        let samples: [(Column, String)] = [(.size, "999,9 MB"), (.date, "00.00.0000 00:00"), (.permissions, "drwxr-xr-x")]
        for (column, sample) in samples {
            let width = ceil((sample as NSString).size(withAttributes: [.font: AppFont.digits]).width) + 12
            table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(column.rawValue))?.width = width
        }
        fitColumns()
    }

    private var jumpPrefix = ""
    private var jumpTime = Date.distantPast

    @objc private func themeChanged() {
        refreshChrome()
        table.backgroundColor = Theme.background
        table.reloadData()
        table.needsDisplay = true
        table.headerView?.needsDisplay = true
    }

    @objc private func fontChanged() {
        pathLabel.font = AppFont.interface(AppFont.size - 1)
        badge.font = AppFont.interface(11, bold: true)
        status.font = AppFont.interface(12)
        table.rowHeight = AppFont.rowHeight
        fitColumnsToFont()
        for column in table.tableColumns {
            guard let cell = column.dataCell as? NSTextFieldCell else { continue }
            cell.font = column.identifier.rawValue == Column.name.rawValue ? AppFont.list() : AppFont.digits
        }
        table.reloadData()
    }

    func relabel() {
        relabelColumns()
        refreshChrome()
        updateStatus()
        table.reloadData()
    }

    /// Colors that say which panel keys go to.
    func refreshChrome() {
        onChromeChange?()
        let active = isActive
        table.isActivePanel = active
        view.layer?.borderColor = Theme.resolved(active ? Theme.accent : Theme.border).cgColor
        header.layer?.backgroundColor = (active ? Theme.resolved(Theme.accent) : NSColor.clear).cgColor
        badge.textColor = active ? Theme.onAccent : Theme.secondaryText
        pathLabel.textColor = active ? Theme.onAccent : Theme.secondaryText
        badge.stringValue = badgeTitle
        if let archiveReturn {
            pathLabel.stringValue = archiveReturn.name + (path == "/" ? "" : path)
        } else {
            pathLabel.stringValue = path
        }
        if let site {
            var title = site.name
            if let ftp = source as? FTPClient, site.mode == .auto {
                title += ftp.currentMode == .auto ? "" : " · \(L10n.t("mode.\(ftp.currentMode.rawValue)"))"
            } else if site.proto != .ssh {
                title += " · \(L10n.t("mode.\(site.mode.rawValue)"))"
            }
            siteButton.title = title
        } else {
            siteButton.title = L10n.t("panel.connect")
            siteButton.toolTip = "⌘K"
        }
    }

    // MARK: Loading

    func connect(site: Site?, source: FileSource, path: String, completion: ((Error?) -> Void)? = nil) {
        switchSource(site: site, source: source, path: path, archive: nil, select: nil, completion: completion)
    }

    /// Opens an archive like a folder. Going up from its top returns to where it was opened.
    func enterArchive(_ archive: ArchiveSource, name: String, completion: ((Error?) -> Void)? = nil) {
        let back = ArchiveReturn(source: source, site: site, path: path, name: name, previous: archiveReturn)
        switchSource(site: nil, source: archive, path: "/", archive: back, select: nil, completion: completion)
    }

    func leaveArchive() {
        guard let back = archiveReturn else { return }
        switchSource(site: back.site, source: back.source, path: back.path, archive: back.previous, select: back.name, completion: nil)
    }

    private func switchSource(site: Site?, source: FileSource, path: String, archive: ArchiveReturn?, select: String?, completion: ((Error?) -> Void)?) {
        let previous = (self.source, self.site, self.path, self.archiveReturn)
        self.source = source
        self.site = site
        self.archiveReturn = archive
        marked.removeAll()
        load(path: path, select: select) { [weak self] error in
            if let error, let self {
                self.source = previous.0
                self.site = previous.1
                self.path = previous.2
                self.archiveReturn = previous.3
                self.refreshChrome()
                if completion == nil { self.onError?(error.localizedDescription) }
            }
            completion?(error)
        }
    }

    func load(path newPath: String, select: String?, completion: ((Error?) -> Void)? = nil) {
        loadToken += 1
        let token = loadToken
        isLoading = true
        updateStatus()
        let currentSource = source
        queue.async { [weak self] in
            do {
                let entries = try currentSource.list(newPath)
                DispatchQueue.main.async {
                    guard let self, self.loadToken == token else { return }
                    if newPath != self.path {
                        self.marked.removeAll()
                        self.computedSizes.removeAll()
                        // A new folder starts at the top, not at the old row number.
                        self.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                    }
                    self.path = newPath
                    self.all = entries
                    self.rememberTab()
                    self.isLoading = false
                    self.watchFolder()
                    self.rebuild(keeping: select)
                    self.refreshChrome()
                    self.onPathChange?()
                    completion?(nil)
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self, self.loadToken == token else { return }
                    self.isLoading = false
                    self.updateStatus()
                    if let completion { completion(error) } else { self.onError?(error.localizedDescription) }
                }
            }
        }
    }

    func reload(completion: ((Error?) -> Void)? = nil) {
        load(path: path, select: cursorEntry?.name, completion: completion)
    }

    /// A folder on this Mac is watched, so files that other programs add, change or remove show up by themselves.
    private func watchFolder() {
        guard source is LocalSource, !isInArchive else { return watcher.stop() }
        watcher.watch(path) { [weak self] in
            guard let self, !self.isLoading, self.table.editedRow < 0 else { return }
            self.reload()
        }
    }

    private func rebuild(keeping name: String?) {
        let index = max(0, table.selectedRow)
        var visible = showHidden ? all : all.filter { !$0.isHidden }
        let key = sortKey
        let ascending = ascending
        visible.sort { a, b in
            // "recent" mixes folders and files, the newest of either on top.
            if key != "recent", a.isDirectory != b.isDirectory { return a.isDirectory }
            let order: Bool
            switch key {
            case "size" where a.size != b.size: order = a.size < b.size
            case "date" where a.date != b.date, "recent" where a.date != b.date: order = (a.date ?? .distantPast) < (b.date ?? .distantPast)
            case "ext":
                let left = (a.name as NSString).pathExtension, right = (b.name as NSString).pathExtension
                let compared = left.localizedStandardCompare(right)
                order = compared == .orderedSame ? a.name.localizedStandardCompare(b.name) == .orderedAscending : compared == .orderedAscending
            default: order = a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            return ascending ? order : !order
        }
        if path != "/" || isInArchive { visible.insert(FileEntry(name: "..", isDirectory: true), at: 0) }
        rows = visible
        let names = Set(rows.map(\.name))
        marked = marked.intersection(names)
        table.reloadData()
        let target = name.flatMap { wanted in rows.firstIndex { $0.name == wanted } } ?? min(index, max(0, rows.count - 1))
        if !rows.isEmpty {
            table.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
            table.scrollRowToVisible(target)
        }
        updateStatus()
    }

    private func updateStatus() {
        if isLoading {
            status.stringValue = L10n.t("status.loading")
            return
        }
        let real = rows.filter { $0.name != ".." }
        let size = { (list: [FileEntry]) in list.reduce(Int64(0)) { $0 + (self.computedSizes[$1.name] ?? $1.size) } }
        let picked = real.filter { marked.contains($0.name) }
        if picked.isEmpty {
            status.textColor = .secondaryLabelColor
            status.stringValue = L10n.t("status.items", String(real.count), Format.size(size(real)))
        } else {
            status.textColor = Theme.warning
            status.stringValue = L10n.t("status.marked", String(picked.count), String(real.count), Format.size(size(picked)))
        }
    }

    // MARK: Actions

    func toggleMark(at row: Int, advance: Bool) {
        guard row >= 0, row < rows.count else { return }
        let name = rows[row].name
        if name != ".." {
            if marked.contains(name) { marked.remove(name) } else { marked.insert(name) }
            table.reloadData(forRowIndexes: IndexSet(integer: row), columnIndexes: IndexSet(integersIn: 0..<table.numberOfColumns))
        }
        if advance { moveCursor(to: row + 1) }
        updateStatus()
        onMarksChange?()
    }

    /// Pressing a letter goes to the next name starting with it, and the same letter again to the one after.
    /// Different letters typed quickly narrow the search, as in "in" for index.php.
    func jumpToName(typed: String) -> Bool {
        guard let scalar = typed.unicodeScalars.first, !CharacterSet.controlCharacters.contains(scalar), scalar.value < 0xF700 || scalar.value > 0xF8FF, !rows.isEmpty else { return false }
        let now = Date()
        let isFresh = now.timeIntervalSince(jumpTime) > 1
        jumpTime = now
        var prefix = isFresh ? typed : jumpPrefix + typed
        if !isFresh, prefix.count > 1, Set(prefix) == [Character(typed)] || TextMatcher.hasPrefix(jumpPrefix, typed), jumpPrefix.count == 1 {
            prefix = jumpPrefix
        }
        let current = table.selectedRow
        func search(_ wanted: String, from start: Int) -> Int? {
            (0..<rows.count).lazy.map { (start + $0) % self.rows.count }.first {
                self.rows[$0].name != ".." && TextMatcher.hasPrefix(self.rows[$0].name, wanted)
            }
        }
        // A single letter always moves on; a longer prefix may already be on the right row.
        var found = search(prefix, from: prefix.count == 1 ? current + 1 : max(0, current))
        if found == nil, prefix.count > 1 {
            prefix = typed
            found = search(prefix, from: current + 1)
        }
        jumpPrefix = prefix
        if let found { moveCursor(to: found) }
        return true
    }

    func moveCursor(to row: Int) {
        guard !rows.isEmpty else { return }
        let target = min(max(0, row), rows.count - 1)
        table.selectRowIndexes(IndexSet(integer: target), byExtendingSelection: false)
        table.scrollRowToVisible(target)
    }

    func select(name: String) {
        if let index = rows.firstIndex(where: { $0.name == name }) { moveCursor(to: index) }
    }

    func activateCursor() {
        guard let entry = cursorEntry else { return }
        if entry.name == ".." {
            goUp()
        } else if entry.isDirectory {
            load(path: PathUtil.join(path, entry.name), select: nil)
        } else {
            onOpen?(entry)
        }
    }

    func goUp() {
        guard path != "/" else { return leaveArchive() }
        load(path: PathUtil.parent(path), select: PathUtil.lastComponent(path))
    }

    /// Shift+click: marks everything from the cursor to the clicked row, and the cursor moves there.
    func markRange(to row: Int) {
        guard row >= 0, row < rows.count else { return }
        let start = table.selectedRow >= 0 ? table.selectedRow : row
        for index in min(start, row)...max(start, row) where rows[index].name != ".." {
            marked.insert(rows[index].name)
        }
        table.reloadData()
        moveCursor(to: row)
        updateStatus()
        onMarksChange?()
    }

    /// Ctrl+A or ⌘A: marks everything. Pressed again it clears the marks.
    func markAll() {
        let names = Set(rows.map(\.name).filter { $0 != ".." })
        marked = marked == names ? [] : names
        table.reloadData()
        updateStatus()
        onMarksChange?()
    }

    /// Num+ and Num-: marks or unmarks the names that fit a mask like "*.jpg;*.png". Folders only when asked.
    func mark(matching mask: String, folders: Bool, on: Bool) {
        let matcher = NameMatcher(mask, caseSensitive: false)
        for entry in rows where entry.name != ".." && (folders || !entry.isDirectory) && matcher.matches(entry.name) {
            if on { marked.insert(entry.name) } else { marked.remove(entry.name) }
        }
        marksChanged()
    }

    /// Num*: files that were marked are unmarked and the others marked. Folders stay as they are.
    func invertMarks() {
        for entry in rows where entry.name != ".." && !entry.isDirectory {
            if marked.contains(entry.name) { marked.remove(entry.name) } else { marked.insert(entry.name) }
        }
        marksChanged()
    }

    /// Marks every file with the extension of the one under the cursor.
    func markSameExtension() {
        guard let cursor = cursorEntry, cursor.name != "..", !cursor.isDirectory else { return }
        let ext = (cursor.name as NSString).pathExtension.lowercased()
        for entry in rows where !entry.isDirectory && (entry.name as NSString).pathExtension.lowercased() == ext {
            marked.insert(entry.name)
        }
        marksChanged()
    }

    private func marksChanged() {
        table.reloadData()
        updateStatus()
        onMarksChange?()
    }

    // MARK: Tabs

    /// One folder tab. A tab opened inside an archive keeps the folder the archive is in.
    struct FolderTab {
        var site: Site?
        var source: FileSource
        var path: String
    }

    /// Empty while the panel has a single folder: the tab row only shows from the second tab.
    private(set) var tabs: [FolderTab] = []
    private(set) var tabIndex = 0

    private var currentTab: FolderTab {
        var outer = archiveReturn
        while let previous = outer?.previous { outer = previous }
        if let outer { return FolderTab(site: outer.site, source: outer.source, path: outer.path) }
        return FolderTab(site: site, source: source, path: path)
    }

    private func rememberTab() {
        guard tabs.indices.contains(tabIndex) else { return }
        tabs[tabIndex] = currentTab
        refreshTabBar()
    }

    /// Ctrl+T: a new tab on the same folder.
    func newTab() {
        if tabs.isEmpty { tabs = [currentTab] }
        tabs.insert(currentTab, at: tabIndex + 1)
        tabIndex += 1
        refreshTabBar()
    }

    /// Ctrl+W: closes the tab, unless it is the only one.
    func closeTab() {
        guard tabs.count > 1 else { return }
        tabs.remove(at: tabIndex)
        let next = min(tabIndex, tabs.count - 1)
        if tabs.count == 1 {
            let only = tabs[0]
            tabs = []
            tabIndex = 0
            open(only)
        } else {
            tabIndex = next
            open(tabs[next])
        }
        refreshTabBar()
    }

    /// Ctrl+Tab and Ctrl+Shift+Tab.
    func switchTab(by step: Int) {
        guard tabs.count > 1 else { return }
        selectTab((tabIndex + step + tabs.count) % tabs.count)
    }

    func selectTab(_ index: Int) {
        guard tabs.indices.contains(index), index != tabIndex else { return }
        rememberTab()
        tabIndex = index
        open(tabs[index])
        refreshTabBar()
    }

    private func open(_ tab: FolderTab) {
        if tab.source === source, archiveReturn == nil {
            load(path: tab.path, select: nil)
        } else {
            switchSource(site: tab.site, source: tab.source, path: tab.path, archive: nil, select: nil, completion: nil)
        }
    }

    private func refreshTabBar() {
        let shown = tabs.count > 1
        tabBar.isHidden = !shown
        tabBarHeight.constant = shown ? 24 : 0
        tabBar.arrangedSubviews.forEach { $0.removeFromSuperview() }
        guard shown else { return }
        for (index, tab) in tabs.enumerated() {
            let name = tab.path == "/" ? "/" : PathUtil.lastComponent(tab.path)
            let button = NSButton(title: (tab.site.map { $0.name + ": " } ?? "") + name, target: self, action: #selector(tabClicked(_:)))
            button.bezelStyle = .recessed
            button.setButtonType(.pushOnPushOff)
            button.controlSize = .small
            button.font = AppFont.interface(11, bold: index == tabIndex)
            button.state = index == tabIndex ? .on : .off
            button.tag = index
            button.refusesFirstResponder = true
            button.toolTip = (tab.site.map { $0.host + " " } ?? "") + tab.path + "\n" + L10n.t("tabs.tip")
            button.lineBreakMode = .byTruncatingMiddle
            button.widthAnchor.constraint(lessThanOrEqualToConstant: 160).isActive = true
            tabBar.addArrangedSubview(button)
        }
    }

    @objc private func tabClicked(_ sender: NSButton) {
        // Option-click closes a tab, as a middle click does elsewhere.
        if NSEvent.modifierFlags.contains(.option) {
            if sender.tag != tabIndex { selectTab(sender.tag) }
            closeTab()
        } else {
            selectTab(sender.tag)
            sender.state = .on
        }
        table.window?.makeFirstResponder(table)
    }

    func clearMarks() {
        marked.removeAll()
        table.reloadData()
        updateStatus()
        onMarksChange?()
    }

    func setComputedSize(_ size: Int64, for name: String) {
        computedSizes[name] = size
        table.reloadData()
        updateStatus()
    }

    @objc private func doubleClicked() {
        if table.clickedRow >= 0 { activateCursor() }
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    // MARK: Dragging

    /// Files dropped here, the folder row they landed on if any, and whether they should move.
    var onDropFiles: (([URL], String?, Bool) -> Void)?

    /// Only a file on this Mac can be handed to Finder as it is.
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? {
        guard !source.isRemote, !isInArchive, row >= 0, row < rows.count, rows[row].name != ".." else { return nil }
        return URL(fileURLWithPath: PathUtil.join(path, rows[row].name)) as NSURL
    }

    /// The folder files dragged to `row` go into: that row if it is a folder, otherwise the panel's own.
    func dropFolder(row: Int, operation: NSTableView.DropOperation) -> String? {
        guard operation == .on, row >= 0, row < rows.count, rows[row].isDirectory, rows[row].name != ".." else { return nil }
        return PathUtil.join(path, rows[row].name)
    }

    func tableView(_ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        guard !isInArchive else { return [] }
        if dropFolder(row: row, operation: operation) == nil { tableView.setDropRow(-1, dropOperation: .on) }
        return info.draggingSourceOperationMask == .move ? .move : .copy
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return false }
        onDropFiles?(urls, dropFolder(row: row, operation: dropOperation), info.draggingSourceOperationMask == .move)
        return true
    }

    private func icon(for entry: FileEntry) -> NSImage {
        let image: NSImage
        if entry.isDirectory {
            image = NSWorkspace.shared.icon(for: .folder)
        } else {
            let type = UTType(filenameExtension: (entry.name as NSString).pathExtension) ?? .data
            image = NSWorkspace.shared.icon(for: type)
        }
        return image
    }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        let entry = rows[row]
        switch Column(rawValue: tableColumn?.identifier.rawValue ?? "") {
        case .icon: return icon(for: entry)
        case .name: return entry.name
        case .size:
            if entry.name == ".." { return "" }
            if entry.isDirectory {
                if let computed = computedSizes[entry.name] { return Format.size(computed) }
                return "<DIR>"
            }
            return Format.size(entry.size)
        case .date: return Format.date(entry.date)
        case .permissions: return entry.permissions ?? ""
        case .owner: return entry.owner ?? ""
        case .none: return nil
        }
    }

    func tableView(_ tableView: NSTableView, willDisplayCell cell: Any, for tableColumn: NSTableColumn?, row: Int) {
        guard let text = cell as? NSTextFieldCell, row < rows.count else { return }
        let entry = rows[row]
        let isMarked = marked.contains(entry.name)
        let highlighted = tableView.selectedRow == row && isActive
        if isMarked {
            text.textColor = highlighted ? Theme.markedOnAccent : Theme.marked
        } else if highlighted {
            text.textColor = Theme.onAccent
        } else {
            text.textColor = entry.isHidden && entry.name != ".." ? Theme.hiddenText : Theme.text
        }
        if tableColumn?.identifier.rawValue == Column.name.rawValue {
            text.font = AppFont.list(bold: isMarked)
            (text as? TaggedNameCell)?.tagBits = TaggedNameCell.bits(for: entry.tags)
        }
    }

    /// Names start A to Z; sizes and dates start with the largest and newest. The same key again reverses it.
    func sort(by key: String) {
        let ascending = key == sortKey ? !self.ascending : (key == "name" || key == "ext")
        table.sortDescriptors = [NSSortDescriptor(key: key, ascending: ascending)]
    }

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard let first = tableView.sortDescriptors.first, let key = first.key else { return }
        sortKey = key
        ascending = first.ascending
        rebuild(keeping: cursorEntry?.name)
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        table.setNeedsDisplay(table.visibleRect)
        onCursorChange?()
    }

    // MARK: Rename in place

    /// Opens the name for typing, with the part before the extension selected.
    func beginRename(row: Int) {
        guard row >= 0, row < rows.count, rows[row].name != "..", !isInArchive,
              let column = table.tableColumns.firstIndex(where: { $0.identifier.rawValue == Column.name.rawValue }) else { return }
        renaming = rows[row]
        table.editColumn(column, row: row, with: nil, select: true)
        if let editor = table.currentEditor() {
            let name = rows[row].name as NSString
            let stem = rows[row].isDirectory || name.pathExtension.isEmpty ? name.length : (name.deletingPathExtension as NSString).length
            editor.selectedRange = NSRange(location: 0, length: stem)
        }
    }

    func tableView(_ tableView: NSTableView, shouldEdit tableColumn: NSTableColumn?, row: Int) -> Bool {
        renaming != nil && row < rows.count && rows[row].name == renaming?.name && tableColumn?.identifier.rawValue == Column.name.rawValue
    }

    func tableView(_ tableView: NSTableView, setObjectValue object: Any?, for tableColumn: NSTableColumn?, row: Int) {
        guard let entry = renaming else { return }
        renaming = nil
        let name = (object as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != entry.name, !name.contains("/"), name != ".", name != ".." else { return }
        onInlineRename?(entry, name)
    }

    func renameEnded() {
        renaming = nil
        table.window?.makeFirstResponder(table)
    }
}
