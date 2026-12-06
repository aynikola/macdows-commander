import AppKit
import MacdowsCore

/// The SSH connections: add, edit, delete and connect. Shown as a sheet on a main window, apart from the site manager,
/// which is for FTP, FTPS and SFTP servers.
final class SSHManagerController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    enum Result {
        case cancelled
        case saved
        case connect(SSHConnection)
    }

    private let store: SSHStore
    private(set) var connections: [SSHConnection]
    private var passwords: [UUID: String] = [:]
    private var deleted: [UUID] = []
    private var selected: Int
    private var showing = -1
    private var confirmDelete = false
    var onFinish: ((Result) -> Void)?

    private let list = NSTableView()
    let nameField = NSTextField()
    let hostField = NSTextField()
    let portField = NSTextField()
    let userField = NSTextField()
    let passwordField = NSSecureTextField()
    let keyField = NSTextField()
    let jumpPopup = NSPopUpButton()
    let commandField = NSTextField()
    private let deleteButton = NSButton()
    private let helpLabel = NSTextField(wrappingLabelWithString: "")

    /// `startNew` begins with an empty connection, for the "New SSH connection" menu item.
    init(store: SSHStore, selecting id: UUID?, startNew: Bool = false) {
        self.store = store
        connections = store.load()
        selected = max(0, connections.firstIndex { $0.id == id } ?? 0)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 430), styleMask: [.titled], backing: .buffered, defer: false)
        super.init(window: window)
        Theme.apply(to: window)
        build()
        if connections.isEmpty || startNew {
            addConnection()
        } else {
            list.reloadData()
            showSelected()
        }
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    private func label(_ key: String) -> NSTextField {
        let field = NSTextField(labelWithString: L10n.t(key))
        field.alignment = .right
        return field
    }

    private func button(_ key: String, _ action: Selector) -> NSButton {
        let button = NSButton(title: L10n.t(key), target: self, action: action)
        button.bezelStyle = .rounded
        return button
    }

    private func build() {
        guard let content = window?.contentView else { return }

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("connection"))
        column.width = 190
        column.isEditable = false
        list.addTableColumn(column)
        list.headerView = nil
        list.rowHeight = 22
        list.allowsEmptySelection = false
        let listScroll = NSScrollView()
        listScroll.documentView = list
        listScroll.hasVerticalScroller = true
        listScroll.borderType = .bezelBorder
        listScroll.translatesAutoresizingMaskIntoConstraints = false
        listScroll.widthAnchor.constraint(equalToConstant: 210).isActive = true
        listScroll.heightAnchor.constraint(equalToConstant: 300).isActive = true

        deleteButton.title = L10n.t("sites.delete")
        deleteButton.target = self
        deleteButton.action = #selector(deleteAction)
        deleteButton.bezelStyle = .rounded
        let left = NSStackView(views: [listScroll, NSStackView(views: [button("ssh.add", #selector(addAction)), deleteButton])])
        left.orientation = .vertical
        left.alignment = .leading
        left.spacing = 8

        portField.widthAnchor.constraint(equalToConstant: 64).isActive = true
        hostField.setContentHuggingPriority(.init(1), for: .horizontal)
        hostField.widthAnchor.constraint(greaterThanOrEqualToConstant: 280).isActive = true
        let hostRow = NSStackView(views: [hostField, label("sites.port"), portField])
        hostRow.spacing = 6
        passwordField.placeholderString = L10n.t("sites.passwordHint")
        keyField.placeholderString = L10n.t("sites.keyHint")
        keyField.setContentHuggingPriority(.init(1), for: .horizontal)
        keyField.widthAnchor.constraint(greaterThanOrEqualToConstant: 280).isActive = true
        // One line each: a placeholder must not wrap into a tall row.
        for field in [nameField, hostField, userField, passwordField, keyField, commandField] {
            field.cell?.wraps = false
            field.cell?.isScrollable = true
            field.lineBreakMode = .byTruncatingTail
        }
        let keyRow = NSStackView(views: [keyField, button("sites.keyChoose", #selector(chooseKeyAction))])
        keyRow.spacing = 6
        commandField.placeholderString = L10n.t("sites.commandHint")
        commandField.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        nameField.delegate = self

        let grid = NSGridView(views: [
            [label("sites.name"), nameField],
            [label("sites.host"), hostRow],
            [label("sites.username"), userField],
            [label("sites.password"), passwordField],
            [label("sites.keyFile"), keyRow],
            [label("sites.jump"), jumpPopup],
            [label("sites.command"), commandField],
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.column(at: 0).xPlacement = .trailing
        grid.column(at: 1).width = 400
        grid.cell(atColumnIndex: 1, rowIndex: 5).xPlacement = .leading

        helpLabel.font = .systemFont(ofSize: 11)
        helpLabel.textColor = .secondaryLabelColor
        helpLabel.stringValue = L10n.t("ssh.help")
        helpLabel.preferredMaxLayoutWidth = 480
        // The rows keep their own height; any room left over goes under the help text, not into one row.
        grid.setContentHuggingPriority(.required, for: .vertical)
        grid.setContentCompressionResistancePriority(.required, for: .vertical)
        let filler = NSView()
        filler.setContentHuggingPriority(.init(1), for: .vertical)
        let right = NSStackView(views: [grid, helpLabel, filler])
        right.orientation = .vertical
        right.alignment = .leading
        right.spacing = 10

        let body = NSStackView(views: [left, right])
        body.alignment = .top
        body.spacing = 16

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let cancel = button("common.cancel", #selector(cancelAction))
        cancel.keyEquivalent = "\u{1b}"
        let connect = button("sites.connect", #selector(connectAction))
        connect.keyEquivalent = "\r"
        let buttons = NSStackView(views: [spacer, cancel, button("sites.save", #selector(saveAction)), connect])

        let root = NSStackView(views: [body, buttons])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 16
        root.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18),
            buttons.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            buttons.leadingAnchor.constraint(equalTo: root.leadingAnchor),
        ])
        // Last, because the list reports its first selection as soon as it has a data source.
        list.dataSource = self
        list.delegate = self
    }

    // MARK: Form

    private func showSelected() {
        guard connections.indices.contains(selected) else { return }
        showing = selected
        let item = connections[selected]
        list.selectRowIndexes(IndexSet(integer: selected), byExtendingSelection: false)
        nameField.stringValue = item.name
        hostField.stringValue = item.host
        portField.stringValue = String(item.port)
        userField.stringValue = item.user
        passwordField.stringValue = passwords[item.id] ?? store.password(for: item.id)
        keyField.stringValue = item.keyFile ?? ""
        commandField.stringValue = item.command ?? ""
        reloadJumpChoices(for: item)
        confirmDelete = false
        deleteButton.title = L10n.t("sites.delete")
    }

    /// Writes the form into the list.
    func readForm() {
        guard connections.indices.contains(showing) else { return }
        var item = connections[showing]
        item.name = nameField.stringValue.trimmingCharacters(in: .whitespaces)
        item.host = hostField.stringValue.trimmingCharacters(in: .whitespaces)
        item.port = Int(portField.stringValue) ?? 22
        item.user = userField.stringValue.trimmingCharacters(in: .whitespaces)
        let key = keyField.stringValue.trimmingCharacters(in: .whitespaces)
        item.keyFile = key.isEmpty ? nil : key
        item.jumpID = jumpPopup.selectedItem?.representedObject as? UUID
        let command = commandField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        item.command = command.isEmpty ? nil : command
        if item.name.isEmpty { item.name = item.host.isEmpty ? L10n.t("ssh.untitled") : item.host }
        connections[showing] = item
        passwords[item.id] = passwordField.stringValue
    }

    /// Every other saved connection can be the way in.
    private func reloadJumpChoices(for item: SSHConnection) {
        jumpPopup.removeAllItems()
        jumpPopup.addItem(withTitle: L10n.t("sites.jumpNone"))
        for other in connections where other.id != item.id {
            jumpPopup.addItem(withTitle: other.name)
            jumpPopup.lastItem?.representedObject = other.id
            if other.id == item.jumpID { jumpPopup.select(jumpPopup.lastItem) }
        }
    }

    @objc private func chooseKeyAction() {
        guard let sheet = window else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".ssh")
        panel.beginSheetModal(for: sheet) { [weak self] response in
            if response == .OK, let url = panel.url { self?.keyField.stringValue = url.path }
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard connections.indices.contains(showing) else { return }
        connections[showing].name = nameField.stringValue
        list.reloadData(forRowIndexes: IndexSet(integer: showing), columnIndexes: IndexSet(integer: 0))
    }

    // MARK: List

    func numberOfRows(in tableView: NSTableView) -> Int { connections.count }

    func tableView(_ tableView: NSTableView, objectValueFor tableColumn: NSTableColumn?, row: Int) -> Any? {
        connections[row].name.isEmpty ? L10n.t("ssh.untitled") : connections[row].name
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = list.selectedRow
        guard row >= 0, row != showing else { return }
        readForm()
        selected = row
        showSelected()
    }

    /// Adds an empty connection and puts the cursor on its name.
    func addConnection() {
        readForm()
        connections.append(SSHConnection(name: L10n.t("ssh.untitled")))
        selected = connections.count - 1
        list.reloadData()
        showSelected()
        window?.makeFirstResponder(nameField)
    }

    @objc private func addAction() { addConnection() }

    @objc private func deleteAction() {
        guard connections.indices.contains(selected) else { return }
        // A saved connection is not removed by one stray click.
        if !confirmDelete {
            confirmDelete = true
            deleteButton.title = L10n.t("sites.confirmDelete")
            return
        }
        deleted.append(connections[selected].id)
        // Connections that went through this one go direct instead.
        for index in connections.indices where connections[index].jumpID == connections[selected].id { connections[index].jumpID = nil }
        connections.remove(at: selected)
        showing = -1
        if connections.isEmpty {
            selected = 0
            list.reloadData()
            addConnection()
            return
        }
        selected = min(selected, connections.count - 1)
        list.reloadData()
        showSelected()
    }

    // MARK: Finish

    /// Saves the list. A connection with nothing to connect to, the empty one that was only started, is not kept.
    func commit() {
        readForm()
        let kept = connections.filter(\.canOpen)
        let dropped = connections.filter { !$0.canOpen }.map(\.id)
        store.save(kept)
        for item in kept { store.setPassword(passwords[item.id] ?? store.password(for: item.id), for: item.id) }
        for id in deleted + dropped { store.setPassword("", for: id) }
    }

    private func finish(_ result: Result) {
        guard let sheet = window, let parent = sheet.sheetParent else { return }
        parent.endSheet(sheet)
        onFinish?(result)
    }

    @objc private func cancelAction() { finish(.cancelled) }

    @objc private func saveAction() {
        commit()
        finish(.saved)
    }

    @objc private func connectAction() {
        commit()
        guard connections.indices.contains(showing), connections[showing].canOpen else {
            NSSound.beep()
            window?.makeFirstResponder(hostField)
            return
        }
        finish(.connect(connections[showing]))
    }
}
