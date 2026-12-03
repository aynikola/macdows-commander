import AppKit
import MacdowsCore

/// Ctrl+M: renames the marked files by a mask, with a live list of old and new names.
final class MultiRenameSheet: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    /// Kept alive while the sheet is open.
    static var current: MultiRenameSheet?

    var onApply: (([(from: String, to: String)], String?) -> Void)?
    let sheetWindow: NSWindow

    private let entries: [FileEntry]
    private let folder: String
    private let others: Set<String>
    private(set) var newNames: [String] = []
    private(set) var problems: [Int: String] = [:]

    let nameMask = NSTextField(string: "[N]")
    let extensionMask = NSTextField(string: "[E]")
    let search = NSTextField(string: "")
    let replace = NSTextField(string: "")
    let regex = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    let caseMode = NSPopUpButton()
    let counterStart = NSTextField(string: "1")
    let counterStep = NSTextField(string: "1")
    let counterDigits = NSPopUpButton()
    private let insertName = NSPopUpButton(frame: .zero, pullsDown: true)
    private let insertExtension = NSPopUpButton(frame: .zero, pullsDown: true)
    private let table = NSTableView()
    private let status = NSTextField(labelWithString: "")
    private let applyButton = NSButton()

    init(entries: [FileEntry], folder: String, others: Set<String>) {
        self.entries = entries
        self.folder = folder
        self.others = others
        sheetWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        super.init()
        sheetWindow.title = L10n.t("rename.multiTitle")
        sheetWindow.minSize = NSSize(width: 640, height: 420)
        build()
        restore()
        refresh()
    }

    // MARK: Layout

    private func build() {
        guard let content = sheetWindow.contentView else { return }
        for field in [nameMask, extensionMask, search, replace, counterStart, counterStep] {
            field.delegate = self
            field.font = AppFont.mono
        }
        for (popup, title) in [(insertName, "[…]"), (insertExtension, "[…]")] {
            popup.addItem(withTitle: title)
            for (token, key) in Self.tokens { popup.addItem(withTitle: "\(token)  \(L10n.t(key))") }
            popup.target = self
            popup.action = #selector(insertToken(_:))
            popup.widthAnchor.constraint(equalToConstant: 64).isActive = true
        }
        caseMode.addItems(withTitles: RenameRule.CaseMode.allCases.map { L10n.t("rename.case.\($0.rawValue)") })
        counterDigits.addItems(withTitles: (1...6).map(String.init))
        for control in [caseMode, counterDigits, regex] as [NSControl] {
            control.target = self
            control.action = #selector(changed)
        }
        regex.title = L10n.t("rename.regex")
        counterStart.widthAnchor.constraint(equalToConstant: 60).isActive = true
        counterStep.widthAnchor.constraint(equalToConstant: 50).isActive = true

        let label = { (key: String) -> NSTextField in
            let field = NSTextField(labelWithString: L10n.t(key))
            field.alignment = .right
            return field
        }
        let grid = NSGridView(views: [
            [label("rename.nameMask"), nameMask, insertName, label("rename.search"), search],
            [label("rename.extMask"), extensionMask, insertExtension, label("rename.replace"), replace],
            [label("rename.counter"), NSStackView(views: [counterStart, label("rename.step"), counterStep, label("rename.digits"), counterDigits]), NSView(), NSView(), regex],
            [label("rename.caseTitle"), caseMode, NSView(), NSView(), NSView()],
        ])
        grid.rowSpacing = 8
        grid.columnSpacing = 8
        grid.column(at: 1).width = 230
        grid.column(at: 4).width = 200
        grid.translatesAutoresizingMaskIntoConstraints = false

        let help = NSTextField(wrappingLabelWithString: L10n.t("rename.help"))
        help.font = AppFont.interface(11)
        help.textColor = .secondaryLabelColor
        help.translatesAutoresizingMaskIntoConstraints = false

        for (id, key) in [("old", "rename.old"), ("new", "rename.new")] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = L10n.t(key)
            column.width = 340
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = AppFont.rowHeight
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.translatesAutoresizingMaskIntoConstraints = false

        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        applyButton.title = L10n.t("rename.start")
        applyButton.bezelStyle = .rounded
        applyButton.keyEquivalent = "\r"
        applyButton.target = self
        applyButton.action = #selector(apply)
        let reset = NSButton(title: L10n.t("rename.reset"), target: self, action: #selector(resetClicked))
        let cancel = NSButton(title: L10n.t("common.cancel"), target: self, action: #selector(close))
        cancel.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [status, NSView(), reset, cancel, applyButton])
        buttons.translatesAutoresizingMaskIntoConstraints = false

        [grid, help, scroll, buttons].forEach { content.addSubview($0) }
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            grid.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -16),
            help.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 10),
            help.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            help.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            scroll.topAnchor.constraint(equalTo: help.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            buttons.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 12),
            buttons.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -14),
        ])
        sheetWindow.initialFirstResponder = nameMask
    }

    static let tokens: [(String, String)] = [
        ("[N]", "rename.token.name"), ("[N1-3]", "rename.token.range"), ("[E]", "rename.token.ext"), ("[C]", "rename.token.counter"),
        ("[Y]-[M]-[D]", "rename.token.date"), ("[h][m][s]", "rename.token.time"), ("[P]", "rename.token.folder"),
    ]

    @objc private func insertToken(_ sender: NSPopUpButton) {
        let index = sender.indexOfSelectedItem - 1
        guard Self.tokens.indices.contains(index) else { return }
        let field = sender === insertName ? nameMask : extensionMask
        field.stringValue += Self.tokens[index].0
        refresh()
    }

    // MARK: Rule

    var rule: RenameRule {
        var rule = RenameRule()
        rule.nameMask = nameMask.stringValue
        rule.extensionMask = extensionMask.stringValue
        rule.search = search.stringValue
        rule.replace = replace.stringValue
        rule.regex = regex.state == .on
        rule.caseMode = RenameRule.CaseMode.allCases[max(0, caseMode.indexOfSelectedItem)]
        rule.counterStart = Int(counterStart.stringValue) ?? 1
        rule.counterStep = Int(counterStep.stringValue) ?? 1
        rule.counterDigits = counterDigits.indexOfSelectedItem + 1
        return rule
    }

    /// The last rule is offered again, except the masks, which start plain.
    private func restore() {
        let defaults = UserDefaults.standard
        search.stringValue = defaults.string(forKey: "rename.search") ?? ""
        replace.stringValue = defaults.string(forKey: "rename.replace") ?? ""
        regex.state = defaults.bool(forKey: "rename.regex") ? .on : .off
    }

    @objc private func resetClicked() {
        nameMask.stringValue = "[N]"
        extensionMask.stringValue = "[E]"
        search.stringValue = ""
        replace.stringValue = ""
        regex.state = .off
        caseMode.selectItem(at: 0)
        counterStart.stringValue = "1"
        counterStep.stringValue = "1"
        counterDigits.selectItem(at: 0)
        refresh()
    }

    func controlTextDidChange(_ notification: Notification) { refresh() }
    @objc private func changed() { refresh() }

    func refresh() {
        let rule = self.rule
        newNames = entries.enumerated().map { MultiRenamer.newName(for: $0.element, index: $0.offset, folder: folder, rule: rule) }
        problems = MultiRenamer.problems(old: entries.map(\.name), new: newNames, others: others)
        if rule.regex, !rule.search.isEmpty, (try? NSRegularExpression(pattern: rule.search)) == nil {
            problems[-1] = "regex"
        }
        let changes = zip(entries, newNames).filter { $0.0.name != $0.1 }.count
        if problems[-1] != nil {
            status.stringValue = L10n.t("rename.badRegex")
            status.textColor = .systemRed
        } else if !problems.isEmpty {
            status.stringValue = L10n.t("rename.problems", String(problems.count))
            status.textColor = .systemRed
        } else {
            status.stringValue = L10n.t("rename.summary", String(changes), String(entries.count))
            status.textColor = .secondaryLabelColor
        }
        applyButton.isEnabled = problems.isEmpty && changes > 0
        table.reloadData()
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let isNew = tableColumn?.identifier.rawValue == "new"
        let field = NSTextField(labelWithString: isNew ? newNames[row] : entries[row].name)
        field.font = AppFont.mono
        field.lineBreakMode = .byTruncatingMiddle
        if isNew {
            if let problem = problems[row] {
                field.textColor = .systemRed
                field.toolTip = L10n.t("rename.problem.\(problem)")
            } else if newNames[row] != entries[row].name {
                field.textColor = .controlAccentColor
            }
        }
        return field
    }

    // MARK: Finish

    @objc private func apply() {
        refresh()
        guard applyButton.isEnabled else { return }
        let defaults = UserDefaults.standard
        defaults.set(search.stringValue, forKey: "rename.search")
        defaults.set(replace.stringValue, forKey: "rename.replace")
        defaults.set(regex.state == .on, forKey: "rename.regex")
        let steps = MultiRenamer.steps(old: entries.map(\.name), new: newNames)
        let select = newNames.first
        close()
        onApply?(steps, select)
    }

    @objc private func close() {
        sheetWindow.sheetParent?.endSheet(sheetWindow)
        sheetWindow.orderOut(nil)
        Self.current = nil
    }
}
