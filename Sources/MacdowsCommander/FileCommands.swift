import AppKit
import MacdowsCore

/// Windows Commander's Files and Mark menu commands: multi-rename, mark by mask, copy names,
/// attributes, split and join, folder tabs and folder sync.
extension MainWindowController {
    // MARK: Mark (Num+, Num-, Num*)

    @objc func markGroupClicked(_ sender: Any?) { askForMask(mark: true) }
    @objc func unmarkGroupClicked(_ sender: Any?) { askForMask(mark: false) }
    @objc func invertMarksClicked(_ sender: Any?) { active.invertMarks() }
    @objc func markSameExtensionClicked(_ sender: Any?) { active.markSameExtension() }

    private func askForMask(mark: Bool) {
        let panel = active
        let alert = NSAlert()
        alert.messageText = L10n.t(mark ? "mark.title" : "unmark.title")
        alert.informativeText = L10n.t("mark.hint")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        let ext = panel.cursorEntry.map { ($0.name as NSString).pathExtension } ?? ""
        field.stringValue = UserDefaults.standard.string(forKey: "mark.lastMask") ?? (ext.isEmpty ? "*" : "*." + ext)
        let folders = NSButton(checkboxWithTitle: L10n.t("mark.folders"), target: nil, action: nil)
        let stack = NSStackView(views: [field, folders])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.frame = NSRect(x: 0, y: 0, width: 320, height: 52)
        alert.accessoryView = stack
        alert.addButton(withTitle: L10n.t("common.ok"))
        alert.addButton(withTitle: L10n.t("mark.clearAll"))
        addCancel(to: alert)
        alert.window.initialFirstResponder = field
        present(alert) { button in
            if button == 1 {
                panel.clearMarks()
                return
            }
            let mask = field.stringValue.trimmingCharacters(in: .whitespaces)
            guard button == 0, !mask.isEmpty else { return }
            UserDefaults.standard.set(mask, forKey: "mark.lastMask")
            // "*.*" means every file in Windows, also those without a dot.
            panel.mark(matching: mask == "*.*" ? "*" : mask, folders: folders.state == .on, on: mark)
        }
    }

    // MARK: Copy names

    @objc func copyNamesClicked(_ sender: Any?) { copyNames(withPath: false) }
    @objc func copyPathsClicked(_ sender: Any?) { copyNames(withPath: true) }

    private func copyNames(withPath: Bool) {
        let panel = active
        let names = panel.selection.map { entry -> String in
            guard withPath else { return entry.name }
            let path = PathUtil.join(panel.path, entry.name)
            guard let site = panel.site else { return path }
            let scheme = site.proto == .ssh ? "sftp" : site.proto == .ftp ? "ftp" : "ftps"
            return "\(scheme)://\(site.host)\(site.port == site.proto.defaultPort ? "" : ":\(site.port)")\(path)"
        }
        guard !names.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(names.joined(separator: "\n"), forType: .string)
        showToast(L10n.t("copyNames.done", String(names.count)))
    }

    // MARK: Tabs

    @objc func newTabClicked(_ sender: Any?) { active.newTab() }
    @objc func closeTabClicked(_ sender: Any?) { active.closeTab() }
    @objc func nextTabClicked(_ sender: Any?) { active.switchTab(by: 1) }
    @objc func previousTabClicked(_ sender: Any?) { active.switchTab(by: -1) }

    // MARK: Multi-rename (Ctrl+M)

    @objc func multiRenameClicked(_ sender: Any?) {
        let panel = active
        if blockedByArchive(panel) { return }
        let entries = panel.selection
        guard !entries.isEmpty, let window else { return }
        let others = Set(panel.rows.map(\.name)).subtracting(entries.map(\.name))
        let sheet = MultiRenameSheet(entries: entries, folder: panel.path, others: others)
        sheet.onApply = { [weak self, weak panel] steps, selectName in
            guard let self, let panel else { return }
            let source = panel.source, folder = panel.path
            self.run(panel, select: selectName) {
                for step in steps {
                    try source.rename(from: PathUtil.join(folder, step.from), to: PathUtil.join(folder, step.to))
                }
            }
            panel.clearMarks()
        }
        window.beginSheet(sheet.sheetWindow)
        MultiRenameSheet.current = sheet
    }

    // MARK: Attributes

    @objc func attributesClicked(_ sender: Any?) {
        let panel = active
        if blockedByArchive(panel) { return }
        let entries = panel.selection
        guard !entries.isEmpty else { return }
        guard let changer = panel.source as? PermissionChanging else { return showToast(L10n.t("attributes.notHere")) }
        let local = panel.source as? LocalSource
        let start = Permissions.mode(from: entries.first?.permissions) ?? (entries.first?.isDirectory == true ? 0o755 : 0o644)

        let alert = NSAlert()
        alert.messageText = L10n.t("attributes.title", String(entries.count))
        alert.informativeText = entries.prefix(4).map(\.name).joined(separator: ", ") + (entries.count > 4 ? " …" : "")
        let editor = PermissionsEditor(mode: start)
        let changeDate = NSButton(checkboxWithTitle: L10n.t("attributes.date"), target: nil, action: nil)
        let picker = NSDatePicker()
        picker.datePickerElements = [.yearMonthDay, .hourMinuteSecond]
        picker.datePickerStyle = .textFieldAndStepper
        picker.dateValue = entries.first?.date ?? Date()
        changeDate.isEnabled = local != nil
        picker.isEnabled = local != nil
        if local == nil { changeDate.toolTip = L10n.t("attributes.dateLocalOnly") }
        let recursive = NSButton(checkboxWithTitle: L10n.t("attributes.recursive"), target: nil, action: nil)
        recursive.isEnabled = entries.contains { $0.isDirectory }
        let changeMode = NSButton(checkboxWithTitle: L10n.t("attributes.permissions"), target: nil, action: nil)
        changeMode.state = .on
        let stack = NSStackView(views: [changeMode, editor, NSStackView(views: [changeDate, picker]), recursive])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.frame = NSRect(x: 0, y: 0, width: 360, height: 170)
        alert.accessoryView = stack
        alert.addButton(withTitle: L10n.t("attributes.apply"))
        addCancel(to: alert)
        present(alert) { [weak self] button in
            guard let self, button == 0 else { return }
            let mode = changeMode.state == .on ? editor.mode : nil
            let date = changeDate.state == .on ? picker.dateValue : nil
            guard mode != nil || date != nil else { return }
            let source = panel.source, folder = panel.path, deep = recursive.state == .on
            self.run(panel, select: panel.cursorEntry?.name) {
                func apply(_ path: String, isDirectory: Bool) throws {
                    if let mode {
                        // A folder keeps its x where it can be read, or nobody could open it.
                        let folderMode = mode | ((mode & 0o444) >> 2)
                        try changer.setPermissions(path, mode: isDirectory ? folderMode : mode)
                    }
                    if let date, let local { try local.setModificationDate(path, date: date) }
                    guard deep, isDirectory else { return }
                    for child in try source.list(path) where child.name != "." && child.name != ".." && !child.isSymlink {
                        try apply(PathUtil.join(path, child.name), isDirectory: child.isDirectory)
                    }
                }
                for entry in entries { try apply(PathUtil.join(folder, entry.name), isDirectory: entry.isDirectory) }
            }
        }
    }

    // MARK: Split and join

    /// Split and join work on this Mac; the result goes to the other panel when it is a folder here too.
    private func localTarget(for panel: PanelController) -> (folder: URL, panel: PanelController)? {
        let target = panel === left ? right : left
        if !target.source.isRemote, !target.isInArchive { return (URL(fileURLWithPath: target.path), target) }
        return (URL(fileURLWithPath: panel.path), panel)
    }

    @objc func splitClicked(_ sender: Any?) {
        let panel = active
        guard !panel.source.isRemote, !panel.isInArchive else { return showToast(L10n.t("split.localOnly")) }
        guard let entry = panel.cursorEntry, entry.name != "..", !entry.isDirectory, let target = localTarget(for: panel) else { return showToast(L10n.t("split.pickFile")) }
        let alert = NSAlert()
        alert.messageText = L10n.t("split.title", entry.name)
        alert.informativeText = L10n.t("split.info", Format.size(entry.size), target.folder.path)
        let sizes: [(String, Int64)] = [("1.44 MB (diskette)", 1_457_664), ("10 MB", 10 << 20), ("25 MB (e-mail)", 25 << 20), ("100 MB", 100 << 20), ("650 MB (CD)", 650 << 20), ("700 MB (CD)", 700 << 20), ("4095 MB (FAT32)", 4095 << 20), (L10n.t("split.custom"), 0)]
        let popup = NSPopUpButton()
        popup.addItems(withTitles: sizes.map(\.0))
        popup.selectItem(at: 3)
        let custom = NSTextField(string: "50")
        custom.widthAnchor.constraint(equalToConstant: 70).isActive = true
        let stack = NSStackView(views: [popup, custom, NSTextField(labelWithString: "MB")])
        stack.frame = NSRect(x: 0, y: 0, width: 360, height: 28)
        alert.accessoryView = stack
        alert.addButton(withTitle: L10n.t("split.cta"))
        addCancel(to: alert)
        present(alert) { [weak self] button in
            guard let self, button == 0 else { return }
            let index = popup.indexOfSelectedItem
            let size = sizes[index].1 > 0 ? sizes[index].1 : Int64((Double(custom.stringValue.replacingOccurrences(of: ",", with: ".")) ?? 0) * 1_048_576)
            guard size > 0 else { return self.showError(L10n.t("split.badSize")) }
            let file = URL(fileURLWithPath: PathUtil.join(panel.path, entry.name))
            self.runWithProgress(L10n.t("split.working", entry.name), total: entry.size, refresh: [target.panel]) { progress in
                let made = try FileSplitter.split(file, partSize: size, into: target.folder, progress: progress)
                return L10n.t("split.done", String(made.count - 1))
            }
        }
    }

    @objc func joinClicked(_ sender: Any?) {
        let panel = active
        guard !panel.source.isRemote, !panel.isInArchive else { return showToast(L10n.t("split.localOnly")) }
        guard let entry = panel.cursorEntry, !entry.isDirectory, let target = localTarget(for: panel) else { return showToast(L10n.t("join.pick")) }
        var first = URL(fileURLWithPath: PathUtil.join(panel.path, entry.name))
        if first.pathExtension.lowercased() == "crc" { first = first.deletingPathExtension().appendingPathExtension("001") }
        if Int(first.pathExtension) != nil, first.pathExtension.count == 3 { first = first.deletingPathExtension().appendingPathExtension("001") }
        let parts = FileSplitter.parts(from: first)
        guard !parts.isEmpty else { return showToast(L10n.t("join.pick")) }
        let total = parts.reduce(Int64(0)) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0) }
        let name = FileSplitter.info(for: first)?.name ?? first.deletingPathExtension().lastPathComponent
        let alert = NSAlert()
        alert.messageText = L10n.t("join.title", String(parts.count), name)
        alert.informativeText = L10n.t("join.info", target.folder.path)
        alert.addButton(withTitle: L10n.t("join.cta"))
        addCancel(to: alert)
        present(alert) { [weak self] button in
            guard let self, button == 0 else { return }
            self.runWithProgress(L10n.t("join.working", name), total: total, refresh: [target.panel], select: name) { progress in
                let result = try FileSplitter.join(from: first, into: target.folder, progress: progress)
                switch result.verified {
                case true?: return L10n.t("join.verified", result.target.lastPathComponent)
                case false?: throw MCError(L10n.t("join.badCRC", result.target.lastPathComponent))
                case nil: return L10n.t("join.noCRC", result.target.lastPathComponent)
                }
            }
        }
    }

    /// Runs a long file job off the main thread and shows how far it got in the toast.
    private func runWithProgress(_ title: String, total: Int64, refresh: [PanelController], select: String? = nil, work: @escaping (@escaping (Int64) -> Bool) throws -> String) {
        showToast(title)
        let lastShown = Atomic<Date>(.distantPast)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let progress: (Int64) -> Bool = { done in
                let now = Date()
                if now.timeIntervalSince(lastShown.value) > 0.3 {
                    lastShown.value = now
                    let percent = total > 0 ? Int(Double(done) / Double(total) * 100) : 0
                    DispatchQueue.main.async { self?.showToast("\(title) \(percent)%") }
                }
                return true
            }
            do {
                let message = try work(progress)
                DispatchQueue.main.async {
                    self?.showToast(message)
                    refresh.forEach { $0.load(path: $0.path, select: select) }
                }
            } catch {
                DispatchQueue.main.async {
                    self?.showError(error.localizedDescription)
                    refresh.forEach { $0.reload() }
                }
            }
        }
    }

    // MARK: Synchronize folders

    @objc func syncClicked(_ sender: Any?) {
        if blockedByArchive(left) || blockedByArchive(right) { return }
        let sync = SyncWindowController(left: left, right: right)
        sync.onSync = { [weak self] toRight, toLeft in
            guard let self else { return }
            let parallel = [self.left.site, self.right.site].compactMap { $0?.parallel }.min() ?? 4
            if !toRight.files.isEmpty || !toRight.directoriesToCreate.isEmpty {
                self.engine.start(plan: toRight, title: L10n.t("sync.queueRight", String(toRight.files.count)), source: self.left.source, destination: self.right.source, move: false, parallel: parallel)
            }
            if !toLeft.files.isEmpty || !toLeft.directoriesToCreate.isEmpty {
                self.engine.start(plan: toLeft, title: L10n.t("sync.queueLeft", String(toLeft.files.count)), source: self.right.source, destination: self.left.source, move: false, parallel: parallel)
            }
            self.startQueueTimer()
        }
        sync.showWindow(nil)
    }
}

/// A value read and written from more than one thread.
final class Atomic<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}

/// Nine boxes for read, write and run, by owner, group and others, with the number beside them.
final class PermissionsEditor: NSView, NSTextFieldDelegate {
    private var boxes: [NSButton] = []
    private let octal = NSTextField(string: "")

    var mode: Int {
        boxes.enumerated().reduce(0) { $0 | ($1.element.state == .on ? 1 << (8 - $1.offset) : 0) }
    }

    init(mode: Int) {
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: 80))
        let titles = [L10n.t("attributes.read"), L10n.t("attributes.write"), L10n.t("attributes.run")]
        var rows: [[NSView]] = [[NSView()] + titles.map { NSTextField(labelWithString: $0) }]
        for (row, who) in ["attributes.owner", "attributes.group", "attributes.others"].enumerated() {
            var line: [NSView] = [NSTextField(labelWithString: L10n.t(who))]
            for column in 0..<3 {
                let box = NSButton(checkboxWithTitle: "", target: self, action: #selector(boxChanged))
                box.state = mode & (1 << (8 - (row * 3 + column))) != 0 ? .on : .off
                boxes.append(box)
                line.append(box)
            }
            rows.append(line)
        }
        let grid = NSGridView(views: rows)
        grid.rowSpacing = 2
        grid.columnSpacing = 14
        octal.widthAnchor.constraint(equalToConstant: 54).isActive = true
        octal.font = AppFont.mono
        octal.delegate = self
        let stack = NSStackView(views: [grid, octal])
        stack.alignment = .centerY
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        boxChanged()
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    @objc private func boxChanged() { octal.stringValue = String(mode, radix: 8).leftPadded(to: 3) }

    /// The boxes follow the number as it is typed; an unfinished number leaves them as they are.
    func controlTextDidChange(_ notification: Notification) {
        guard octal.stringValue.count == 3, let value = Int(octal.stringValue, radix: 8), value >= 0, value <= 0o777 else { return }
        for (index, box) in boxes.enumerated() { box.state = value & (1 << (8 - index)) != 0 ? .on : .off }
    }
}

private extension String {
    func leftPadded(to length: Int) -> String { String(repeating: "0", count: max(0, length - count)) + self }
}
