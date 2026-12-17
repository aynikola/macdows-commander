import AppKit
import UniformTypeIdentifiers
import MacdowsCore

final class MainWindowController: NSWindowController, NSTextFieldDelegate, NSWindowDelegate, NSMenuItemValidation {
    var onClose: (() -> Void)?

    let left: PanelController
    let right: PanelController
    let engine = TransferEngine()
    private let store = SiteStore()
    private let favorites = FavoritesStore()
    private let favoriteToggle = NSButton()
    private var favoriteChips: [NSButton] = []
    private(set) var panelSplit: PanelSplitView?

    // What the tests look at: the pane laid over the other panel.
    var sidePaneTitle: String? { sidePane?.title }
    var sidePaneHostPanel: PanelController? { sideHost }
    var sideInfoText: String? { infoContent?.plainText }
    var sidePreview: PreviewPaneContent? { previewContent }

    /// The pane laid over the panel that is not active: size info, preview or the AI chat.
    private enum SideMode { case info, preview, ai }
    private var sidePane: SidePaneView?
    private var sideMode: SideMode?
    private weak var sideHost: PanelController?
    private var sideToken = 0
    private var sideDebounce: DispatchWorkItem?
    private var infoContent: InfoPaneContent?
    private var infoFinderPath: String?
    private var previewContent: PreviewPaneContent?
    private var aiChat: AIChatView?
    private var topBar: NSStackView!
    private var queueTimer: Timer?
    private var siteManager: SiteManagerController?
    private var viewers: [NSWindowController] = []
    let terminalPane = TerminalPane()
    private var terminalHeight: NSLayoutConstraint!
    private var terminalGap: NSLayoutConstraint!
    private var keyMonitor: Any?

    private let queueStack = NSStackView()
    private let queueSummary = NSTextField(labelWithString: "")
    private let editorButton = NSButton()
    private let clearButton = NSButton()
    private let cancelButton = NSButton()
    private var functionButtons: [(key: String, labelKey: String, button: NSButton)] = []
    private let hiddenButton = NSButton()
    private let attributesButton = NSButton()
    private let newWindowButton = NSButton()
    private let searchButton = NSButton()
    private let newFileButton = NSButton()
    let pathField = NSTextField()
    private var dropSources: [PanelController] = []
    private let mirrorButton = NSButton()
    private let compareButton = NSButton()
    private let packButton = NSButton()
    private let helpButton = NSButton()
    private let ftpButton = NSButton()
    private let terminalMenuButton = NSButton()
    private var searchWindows: [SearchWindowController] = []
    private var packFolders: [URL] = []
    private let toast = NSTextField(labelWithString: "")
    private var toastTimer: Timer?

    // Files downloaded for preview or opening, reused while nothing about them changes.
    private let temporaryRoot: URL
    private let downloadQueue = DispatchQueue(label: "macdows.downloads", qos: .userInitiated)
    private var downloadCache: [String: URL] = [:]
    private var editWatches: [EditWatch] = []
    private var editTimer: Timer?

    private final class EditWatch {
        let url: URL
        let remotePath: String
        let source: FileSource
        let panel: PanelController
        var lastChange: Date?
        init(url: URL, remotePath: String, source: FileSource, panel: PanelController) {
            self.url = url
            self.remotePath = remotePath
            self.source = source
            self.panel = panel
            self.lastChange = MainWindowController.modificationDate(url)
        }
    }

    private static func modificationDate(_ url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    init() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let defaults = UserDefaults.standard
        let showHidden = defaults.object(forKey: "showHidden") as? Bool ?? true
        let remembered = defaults.dictionary(forKey: Self.lastFoldersKey) as? [String: String] ?? [:]
        left = PanelController(path: LastFolders.resolve(saved: remembered["left"], home: home), showAttributes: false)
        right = PanelController(path: LastFolders.resolve(saved: remembered["right"], home: home), showAttributes: true)
        left.showHidden = showHidden
        right.showHidden = showHidden
        temporaryRoot = FileManager.default.temporaryDirectory.appendingPathComponent("MacdowsCommander-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)

        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.title = AppVersion.windowTitle
        window.minSize = NSSize(width: 720, height: 480)
        Theme.apply(to: window)
        super.init(window: window)
        window.delegate = self
        // Each new window sits a little lower so stacked ones stay visible.
        window.center()
        window.setFrameOrigin(NSPoint(x: window.frame.origin.x + CGFloat(NSApp.windows.count - 1) * 28, y: window.frame.origin.y - CGFloat(NSApp.windows.count - 1) * 28))

        buildViews(in: window)
        installKeyMonitor()
        wire(left)
        wire(right)
        relabel()
        NotificationCenter.default.addObserver(self, selector: #selector(languageChanged), name: .languageChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(applyInterfaceFonts), name: .appFontChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(favoritesChanged), name: Self.favoritesChangedName, object: nil)
        engine.onBatchFinished = { [weak self] snapshot in self?.batchFinished(snapshot) }

        // open -n "Macdows Commander.app" --args --left <folder> --right <folder>
        let arguments = ProcessInfo.processInfo.arguments
        // Without a flag each panel opens where it was when the app was last used.
        let startPath = { (flag: String, remembered: String) -> String in
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return remembered }
            return arguments[index + 1]
        }
        left.load(path: startPath("--left", left.path), select: nil)
        right.load(path: startPath("--right", right.path), select: nil)
        window.makeFirstResponder(left.table)
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    deinit { NotificationCenter.default.removeObserver(self) }

    // MARK: Layout

    private func topButton(_ button: NSButton, _ action: Selector) {
        button.bezelStyle = .rounded
        button.controlSize = .small
        button.refusesFirstResponder = true
        button.target = self
        button.action = action
    }

    private func buildViews(in window: NSWindow) {
        guard let content = window.contentView else { return }

        topButton(hiddenButton, #selector(toggleHiddenFiles(_:)))
        topButton(attributesButton, #selector(toggleAttributes(_:)))
        topButton(newWindowButton, #selector(newWindowClicked))
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        topButton(favoriteToggle, #selector(toggleFavoriteClicked))
        topButton(searchButton, #selector(showSearch(_:)))
        topButton(newFileButton, #selector(newFileClicked(_:)))
        topButton(mirrorButton, #selector(mirrorClicked(_:)))
        topButton(compareButton, #selector(compareClicked(_:)))
        topButton(packButton, #selector(packClicked))
        topButton(helpButton, #selector(helpClicked))
        topButton(ftpButton, #selector(showFTPMenu(_:)))
        topButton(terminalMenuButton, #selector(showTerminalMenu(_:)))
        // Only what the function key row below does not have.
        let top = NSStackView(views: [favoriteToggle, spacer, newFileButton, compareButton, ftpButton, terminalMenuButton, helpButton, searchButton, packButton, hiddenButton, attributesButton, newWindowButton])
        top.translatesAutoresizingMaskIntoConstraints = false
        top.spacing = 6
        topBar = top

        let split = PanelSplitView(left: left.view, right: right.view)
        panelSplit = split

        queueSummary.font = AppFont.interface(12)
        queueSummary.textColor = .secondaryLabelColor
        queueSummary.lineBreakMode = .byTruncatingTail
        queueSummary.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        topButton(editorButton, #selector(chooseEditorClicked))
        topButton(clearButton, #selector(clearFinished))
        topButton(cancelButton, #selector(cancelTransfers))
        let queueHeader = NSStackView(views: [queueSummary, NSView(), editorButton, cancelButton, clearButton])
        queueHeader.spacing = 8
        queueStack.orientation = .vertical
        queueStack.alignment = .leading
        queueStack.spacing = 3
        let queue = NSStackView(views: [queueHeader, queueStack])
        queue.orientation = .vertical
        queue.alignment = .leading
        queue.spacing = 3
        queue.translatesAutoresizingMaskIntoConstraints = false

        // Windows Commander's own row first, in its order; the keys this app adds follow after a gap.
        let definitions: [(String, String, Selector)] = [
            ("F3", "key.view", #selector(viewClicked)),
            ("F4", "key.edit", #selector(editClicked)),
            ("F5", "key.copy", #selector(copyClicked)),
            ("F6", "key.move", #selector(moveClicked)),
            ("F7", "key.mkdir", #selector(mkdirClicked)),
            ("F8", "key.delete", #selector(deleteClicked)),
            ("⌥F4", "key.html", #selector(htmlEditorClicked)),
            ("F1", "key.favorites", #selector(favoritesClicked)),
            ("F2", "key.same", #selector(mirrorClicked(_:))),
            ("⌃Q", "key.size", #selector(sizeClicked)),
            ("F9", "key.terminal", #selector(terminalClicked)),
            ("F10", "key.write", #selector(writerClicked)),
            ("F11", "key.share", #selector(shareClicked(_:))),
            ("F12", "key.ai", #selector(aiClicked(_:))),
        ]
        var buttons: [NSButton] = []
        for (key, labelKey, action) in definitions {
            let button = NSButton()
            button.bezelStyle = .rounded
            button.refusesFirstResponder = true
            button.target = self
            button.action = action
            functionButtons.append((key, labelKey, button))
            buttons.append(button)
        }
        let bar = NSStackView(views: buttons)
        bar.distribution = .fillEqually
        bar.spacing = 4
        bar.setCustomSpacing(14, after: buttons[6])
        bar.translatesAutoresizingMaskIntoConstraints = false

        toast.translatesAutoresizingMaskIntoConstraints = false
        toast.isHidden = true
        toast.drawsBackground = true
        toast.backgroundColor = Theme.toastBackground
        toast.textColor = Theme.toastText
        toast.alignment = .center
        toast.wantsLayer = true
        toast.layer?.cornerRadius = 6
        toast.layer?.masksToBounds = true
        toast.lineBreakMode = .byTruncatingMiddle

        terminalPane.translatesAutoresizingMaskIntoConstraints = false
        terminalPane.isHidden = true
        terminalPane.onClose = { [weak self] in self?.hideTerminal() }
        terminalPane.onResize = { [weak self] delta in self?.resizeTerminal(by: delta) }
        terminalHeight = terminalPane.heightAnchor.constraint(equalToConstant: 0)
        terminalGap = terminalPane.topAnchor.constraint(equalTo: split.bottomAnchor, constant: 0)

        pathField.translatesAutoresizingMaskIntoConstraints = false
        pathField.font = AppFont.mono
        pathField.lineBreakMode = .byTruncatingHead
        pathField.usesSingleLineMode = true
        pathField.delegate = self
        pathField.placeholderString = L10n.t("path.hint")
        pathField.toolTip = L10n.t("path.hint")
        [top, split, terminalPane, queue, pathField, bar, toast].forEach { content.addSubview($0) }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: content.topAnchor, constant: 6),
            top.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 6),
            top.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -6),
            split.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 6),
            split.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 6),
            split.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -6),
            terminalGap,
            terminalHeight,
            terminalPane.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 6),
            terminalPane.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -6),
            queue.topAnchor.constraint(equalTo: terminalPane.bottomAnchor, constant: 6),
            queue.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 10),
            queue.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),
            queueHeader.widthAnchor.constraint(equalTo: queue.widthAnchor),
            queueStack.widthAnchor.constraint(equalTo: queue.widthAnchor),
            pathField.topAnchor.constraint(equalTo: queue.bottomAnchor, constant: 6),
            pathField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 6),
            pathField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -6),
            bar.topAnchor.constraint(equalTo: pathField.bottomAnchor, constant: 6),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 6),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -6),
            bar.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
            toast.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            toast.bottomAnchor.constraint(equalTo: queue.topAnchor, constant: -12),
            toast.widthAnchor.constraint(lessThanOrEqualTo: content.widthAnchor, constant: -80),
        ])
    }

    private func wire(_ panel: PanelController) {
        panel.table.onKey = { [weak self, weak panel] event in
            guard let self, let panel else { return false }
            return self.handleKey(event, panel: panel)
        }
        panel.onActivate = { [weak self] in self?.refreshActive() }
        panel.onChromeChange = { [weak self] in self?.showActivePath() }
        panel.onCursorChange = { [weak self, weak panel] in
            guard let self, panel === self.active else { return }
            self.showActivePath()
            self.refreshSidePane()
        }
        panel.onMarksChange = { [weak self, weak panel] in
            guard let self, panel === self.active else { return }
            self.refreshSidePane()
        }
        panel.table.onSlowClick = { [weak panel] row in panel?.beginRename(row: row) }
        panel.table.onEditEnded = { [weak panel] in panel?.renameEnded() }
        panel.onInlineRename = { [weak self, weak panel] entry, name in
            guard let self, let panel else { return }
            self.rename(entry, to: name, in: panel)
        }
        panel.onOpen = { [weak self, weak panel] entry in
            guard let self, let panel else { return }
            if let kind = ArchiveKind.detect(entry.name) {
                self.openArchive(entry, kind: kind, in: panel)
            } else {
                self.askToOpen(entry, in: panel)
            }
        }
        panel.onError = { [weak self] message in self?.showError(message) }
        panel.onDropFiles = { [weak self, weak panel] urls, folder, move in
            guard let self, let panel else { return }
            self.dropFiles(urls, into: panel, folder: folder, move: move)
        }
        panel.onPathChange = { [weak self, weak panel] in
            guard let self, let panel else { return }
            self.panelPathChanged(panel)
        }
        panel.siteButton.target = self
        panel.siteButton.action = panel === left ? #selector(leftSiteClicked) : #selector(rightSiteClicked)
    }

    @objc private func languageChanged() { relabel() }

    @objc private func applyInterfaceFonts() {
        for button in [hiddenButton, attributesButton, newWindowButton, favoriteToggle, searchButton, newFileButton, mirrorButton, compareButton, packButton, helpButton, ftpButton, terminalMenuButton, editorButton, clearButton, cancelButton] {
            button.font = AppFont.interface(11)
        }
        functionButtons.forEach { $0.button.font = AppFont.interface(12) }
        queueSummary.font = AppFont.interface(12)
    }

    private func relabel() {
        hiddenButton.title = L10n.t(left.showHidden ? "top.hiddenOn" : "top.hiddenOff")
        attributesButton.title = L10n.t(active.showAttributes ? "top.attributesOn" : "top.attributesOff")
        newWindowButton.title = L10n.t("top.newWindow")
        searchButton.title = L10n.t("top.search")
        newFileButton.title = L10n.t("top.newFile")
        mirrorButton.title = L10n.t("top.mirror")
        mirrorButton.toolTip = L10n.t("top.mirrorTip")
        compareButton.title = L10n.t("top.compare")
        packButton.title = L10n.t("top.pack")
        helpButton.title = L10n.t("top.help")
        ftpButton.title = L10n.t("top.ftp")
        terminalMenuButton.title = L10n.t("top.terminal")
        clearButton.title = L10n.t("queue.clear")
        cancelButton.title = L10n.t("queue.cancel")
        for item in functionButtons {
            item.button.title = "\(item.key)  \(L10n.t(item.labelKey))"
        }
        applyInterfaceFonts()
        left.relabel()
        right.relabel()
        terminalPane.relabel()
        reloadFavorites()
        updateEditorButton()
        updateQueue()
    }

    private func updateEditorButton() {
        editorButton.title = L10n.t("queue.editorIs", usesBuiltInEditor ? L10n.t("editor.builtIn") : editorURL.map(displayName) ?? L10n.t("editor.builtIn"))
    }

    private func refreshActive() {
        if window?.firstResponder === left.table { lastActive = left }
        if window?.firstResponder === right.table { lastActive = right }
        if sideMode != nil, let host = sideHost, active === host { moveSidePane() }
        left.refreshChrome()
        right.refreshChrome()
        left.table.setNeedsDisplay(left.table.visibleRect)
        right.table.setNeedsDisplay(right.table.visibleRect)
        attributesButton.title = L10n.t(active.showAttributes ? "top.attributesOn" : "top.attributesOff")
        updateFavoriteToggle()
        // Tab between panels also switches the terminal, when the other panel has a shell to show.
        if !terminalPane.isHidden, !terminalIsPinned, window?.firstResponder === active.table { presentTerminal(for: active) }
    }

    private var lastActive: PanelController?
    var active: PanelController { lastActive ?? left }
    var other: PanelController { active === left ? right : left }

    func activate(_ panel: PanelController) {
        window?.makeFirstResponder(panel.table)
    }

    // MARK: Keys

    private func handleKey(_ event: NSEvent, panel: PanelController) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags.isEmpty, event.keyCode == 53, sideMode != nil { // Esc
            closeSidePane()
            return true
        }
        if flags == .control, let key = event.charactersIgnoringModifiers, let order = ["1": "name", "2": "size", "3": "date", "4": "recent", "5": "ext"][key] {
            panel.sort(by: order)
            return true
        }
        if flags == .control, event.keyCode == 12 { // Ctrl+Q
            showInfo()
            return true
        }
        if flags == .control, event.charactersIgnoringModifiers?.lowercased() == "a" || event.keyCode == 0 {
            panel.markAll()
            return true
        }
        if flags == .option {
            switch event.keyCode {
            case 122: HelpWindowController.show() // Option+F1
            case 118: openWriter() // Option+F4: the HTML editor with its live preview
            case 69: panel.markSameExtension() // Option+Num+
            case 120: compareFiles() // Option+F2
            case 99: toggleSidePane(.preview) // Option+F3
            case 96: startPack() // Option+F5
            case 101: showFTPMenu(nil) // Option+F9
            case 109: showTerminalMenu(nil) // Option+F10
            case 98: showSearch(nil) // Option+F7
            default: return false
            }
            return true
        }
        if flags.contains(.control), event.keyCode == 48 { // Ctrl+Tab, Ctrl+Shift+Tab
            panel.switchTab(by: flags.contains(.shift) ? -1 : 1)
            return true
        }
        if flags.contains(.command) || flags.contains(.control) || flags.contains(.option) { return false }
        let shift = flags.contains(.shift)
        if event.characters == "*" { // the * on the main keyboard
            panel.markAll()
            return true
        }
        switch event.keyCode {
        case 114: // Insert on PC keyboards reaches macOS as Help
            panel.toggleMark(at: panel.table.selectedRow, advance: true)
        case 49: // Space, for keyboards without Insert
            panel.toggleMark(at: panel.table.selectedRow, advance: true)
        case 48: // Tab
            activate(panel === left ? right : left)
        case 123: activate(left)
        case 124: activate(right)
        case 36, 76:
            // Shift+Enter skips looking inside an archive and offers the associated app.
            if shift, let entry = panel.cursorEntry, !entry.isDirectory {
                askToOpen(entry, in: panel)
            } else {
                panel.activateCursor()
            }
        case 51: panel.goUp()
        case 115: panel.moveCursor(to: 0)
        case 119: panel.moveCursor(to: panel.rows.count - 1)
        case 116: panel.moveCursor(to: panel.table.selectedRow - pageSize(panel))
        case 121: panel.moveCursor(to: panel.table.selectedRow + pageSize(panel))
        case 122: showFavoritesMenu() // F1
        case 120: mirrorPanel() // F2
        case 99: showPreview() // F3
        case 118: edit(forceChoice: shift) // F4
        case 96: startTransfer(move: false) // F5
        case 97: // F6
            if shift { renameCursor() } else { startTransfer(move: true) }
        case 98: // F7
            if shift { makeFile() } else { makeFolder() }
        case 100, 117: deleteSelection() // F8, forward delete
        case 69: markGroupClicked(nil) // Num+
        case 78: unmarkGroupClicked(nil) // Num-
        case 67: panel.markAll() // Num*: everything, and again to clear
        case 101: // F9
            if shift { openTerminal() } else { showTerminal() }
        case 109: openWriter() // F10
        case 103: shareFiles() // F11
        case 111: // F12
            if shift { showInFinder() } else { toggleSidePane(.ai) }
        default:
            return panel.jumpToName(typed: event.characters ?? "")
        }
        return true
    }

    private func pageSize(_ panel: PanelController) -> Int {
        max(1, Int(panel.table.visibleRect.height / panel.table.rowHeight) - 1)
    }

    // MARK: Button and menu actions

    @objc private func favoritesClicked() { showFavoritesMenu() }
    @objc private func htmlEditorClicked() { openWriter() }
    @objc private func sizeClicked() { showInfo() }
    @objc private func viewClicked() { showPreview() }
    @objc private func editClicked() { edit(forceChoice: false) }
    @objc private func copyClicked() {
        if NSEvent.modifierFlags.contains(.option) { startPack() } else { startTransfer(move: false) }
    }
    @objc private func packClicked() { startPack() }
    @objc private func writerClicked() { openWriter() }
    @objc private func helpClicked() { HelpWindowController.show() }
    @objc private func moveClicked() { startTransfer(move: true) }
    @objc private func mkdirClicked() { makeFolder() }
    @objc private func deleteClicked() { deleteSelection() }
    @objc private func terminalClicked() {
        if NSEvent.modifierFlags.contains(.shift) { openTerminal() } else { showTerminal() }
    }
    @objc private func chooseEditorClicked() { edit(forceChoice: true) }
    @objc private func leftSiteClicked() { openSiteManager(for: left) }
    @objc private func rightSiteClicked() { openSiteManager(for: right) }

    @objc private func newWindowClicked() {
        (NSApp.delegate as? AppDelegate)?.newWindow(nil)
    }

    @objc func toggleHiddenFiles(_ sender: Any?) {
        let value = !left.showHidden
        UserDefaults.standard.set(value, forKey: "showHidden")
        left.showHidden = value
        right.showHidden = value
        hiddenButton.title = L10n.t(value ? "top.hiddenOn" : "top.hiddenOff")
    }

    @objc func toggleAttributes(_ sender: Any?) {
        active.showAttributes.toggle()
        attributesButton.title = L10n.t(active.showAttributes ? "top.attributesOn" : "top.attributesOff")
    }

    @objc func refreshPanels(_ sender: Any?) {
        left.reload()
        right.reload()
    }

    @objc func showSiteManager(_ sender: Any?) { openSiteManager(for: active) }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard window?.attachedSheet == nil else { return false }
        // Ctrl shortcuts belong to the panels: in the terminal Ctrl+C stops a command, in a text box Ctrl+T swaps letters.
        if menuItem.keyEquivalentModifierMask.contains(.control) { return window?.firstResponder is PanelTableView }
        return true
    }

    // MARK: Messages

    func showToast(_ message: String) {
        toast.stringValue = "  \(message)  "
        toast.isHidden = false
        toastTimer?.invalidate()
        toastTimer = Timer.scheduledTimer(withTimeInterval: 4.5, repeats: false) { [weak self] _ in
            self?.toast.isHidden = true
        }
    }

    func showError(_ message: String, title: String? = nil) {
        guard let window else { return }
        guard window.attachedSheet == nil else {
            showToast(message)
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title ?? L10n.t("error.title")
        alert.informativeText = message
        alert.addButton(withTitle: L10n.t("common.ok"))
        alert.beginSheetModal(for: window)
    }

    func present(_ alert: NSAlert, handler: @escaping (Int) -> Void) {
        guard let window else { return }
        alert.beginSheetModal(for: window) { response in
            handler(response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue)
        }
    }

    /// macOS only binds Esc to a button titled exactly "Cancel", so translated titles need it set by hand.
    func addCancel(to alert: NSAlert) {
        alert.addButton(withTitle: L10n.t("common.cancel")).keyEquivalent = "\u{1b}"
    }

    private func panelPath(_ panel: PanelController, _ entry: FileEntry) -> String {
        PathUtil.join(panel.path, entry.name)
    }

    // MARK: Copy and move (F5, F6)

    private func startTransfer(move: Bool) {
        let from = active
        let to = other
        if blockedByArchive(to) || (move && blockedByArchive(from)) { return }
        let selection = from.selection
        guard !selection.isEmpty else { return }

        let alert = NSAlert()
        let count = String(selection.count)
        let direction = to.source.isRemote ? "Server" : "Disk"
        alert.messageText = L10n.t("\(move ? "move" : "copy").title\(direction)", count)
        var names = selection.prefix(5).map(\.name).joined(separator: "\n")
        if selection.count > 5 { names += "\n" + L10n.t("copy.more", String(selection.count - 5)) }
        alert.informativeText = names + "\n\n" + L10n.t("copy.target") + ": " + to.path

        let policyLabel = NSTextField(labelWithString: L10n.t("copy.ifExists"))
        let policy = NSPopUpButton()
        let policies = OverwritePolicy.allCases
        policy.addItems(withTitles: policies.map { L10n.t("policy.\($0.rawValue)") })
        let stack = NSStackView(views: [policyLabel, policy])
        stack.frame = NSRect(x: 0, y: 0, width: 400, height: 28)
        alert.accessoryView = stack

        alert.addButton(withTitle: L10n.t(move ? "copy.ctaMove" : "copy.ctaCopy"))
        addCancel(to: alert)
        present(alert) { [weak self] button in
            guard let self, button == 0 else { return }
            self.plan(selection: selection, from: from, to: to, move: move, policy: policies[policy.indexOfSelectedItem])
        }
    }

    private func plan(selection: [FileEntry], from: PanelController, to: PanelController, move: Bool, policy: OverwritePolicy) {
        let source = from.source
        let destination = to.source
        let sourcePath = from.path
        let destinationPath = to.path
        showToast(L10n.t("copy.scanning"))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                var plan = try TransferPlanner.plan(selection: selection, from: source, sourceDirectory: sourcePath, to: destination, destinationDirectory: destinationPath)
                plan.applyPolicy(policy)
                if policy == .rename { try plan.renameConflicts { try destination.list($0).map(\.name) } }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.toast.isHidden = true
                    if policy == .ask && !plan.conflicts.isEmpty {
                        self.resolve(plan: plan, index: 0, from: from, to: to, move: move)
                    } else {
                        self.launch(plan: plan, from: from, to: to, move: move)
                    }
                }
            } catch {
                DispatchQueue.main.async { self?.showError(error.localizedDescription) }
            }
        }
    }

    /// One question per file that would be replaced. Return does nothing here, so a stray key cannot overwrite.
    private func resolve(plan: TransferPlan, index: Int, from: PanelController, to: PanelController, move: Bool) {
        guard index < plan.conflicts.count else {
            launch(plan: plan, from: from, to: to, move: move)
            return
        }
        let conflict = plan.conflicts[index]
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.t("conflict.title")
        var verdict = ""
        if let a = conflict.source.date, let b = conflict.destination.date {
            verdict = L10n.t(a > b ? "conflict.newer" : (a < b ? "conflict.older" : "conflict.same"))
        }
        let line = { (key: String, entry: FileEntry) in
            "\(L10n.t(key)): \(entry.isDirectory ? "<DIR>" : Format.size(entry.size))  \(Format.date(entry.date))"
        }
        alert.informativeText = [
            L10n.t("conflict.count", String(index + 1), String(plan.conflicts.count)),
            "", conflict.relative, "",
            line("conflict.source", conflict.source),
            line("conflict.target", conflict.destination),
            "", verdict,
        ].joined(separator: "\n")

        // Only a file can take a new name: a folder landing on a file has nothing to rename into.
        var choices = [("conflict.overwrite", "o"), ("conflict.overwriteAll", "a"), ("conflict.skip", "s"), ("conflict.skipAll", "k"), ("conflict.cancel", "\u{1b}")]
        if !conflict.source.isDirectory { choices.insert(("conflict.rename", "r"), at: 0) }
        for (key, shortcut) in choices {
            alert.addButton(withTitle: L10n.t(key)).keyEquivalent = shortcut
        }
        present(alert) { [weak self] pressed in
            guard let self else { return }
            var next = plan
            let hasRename = !conflict.source.isDirectory
            if hasRename, pressed == 0 {
                self.askNewName(for: conflict, in: plan, destination: to.source) { [weak self] renamed in
                    guard let self else { return }
                    // Cancelling the name goes back to the same question.
                    self.resolve(plan: renamed ?? plan, index: renamed == nil ? index : index + 1, from: from, to: to, move: move)
                }
                return
            }
            switch hasRename ? pressed - 1 : pressed {
            case 0:
                self.resolve(plan: next, index: index + 1, from: from, to: to, move: move)
            case 1:
                self.launch(plan: next, from: from, to: to, move: move)
            case 2:
                next.skipped.insert(conflict.relative)
                self.resolve(plan: next, index: index + 1, from: from, to: to, move: move)
            case 3:
                next.conflicts[index...].forEach { next.skipped.insert($0.relative) }
                self.launch(plan: next, from: from, to: to, move: move)
            default:
                break // Nothing was transferred, the marks stay.
            }
        }
    }

    /// Files dragged in from Finder or the other panel. A file that exists is asked about, as with F5.
    func dropFiles(_ urls: [URL], into panel: PanelController, folder: String?, move: Bool) {
        let destination = folder ?? panel.path
        let target = panel.source
        // Dropping a file back where it already is does nothing.
        let wanted = urls.filter { target.isRemote || $0.deletingLastPathComponent().path != URL(fileURLWithPath: destination).path }
        guard !wanted.isEmpty else { return }
        showToast(L10n.t("copy.scanning"))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let local = LocalSource()
                var whole = TransferPlan()
                for (parent, group) in Dictionary(grouping: wanted, by: { $0.deletingLastPathComponent().path }) {
                    let names = Set(group.map(\.lastPathComponent))
                    let entries = try local.list(parent).filter { names.contains($0.name) }
                    let part = try TransferPlanner.plan(selection: entries, from: local, sourceDirectory: parent, to: target, destinationDirectory: destination)
                    whole.directoriesToCreate += part.directoriesToCreate
                    whole.files += part.files
                    whole.conflicts += part.conflicts
                    whole.sourceDirectories += part.sourceDirectories
                }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.toast.isHidden = true
                    // The files come from this Mac whatever the panels show, so a panel of its own stands in as the source.
                    let from = PanelController(path: wanted[0].deletingLastPathComponent().path, showAttributes: false)
                    self.dropSources.append(from)
                    if whole.conflicts.isEmpty {
                        self.launch(plan: whole, from: from, to: panel, move: move)
                    } else {
                        self.resolve(plan: whole, index: 0, from: from, to: panel, move: move)
                    }
                }
            } catch {
                DispatchQueue.main.async { self?.showError(error.localizedDescription) }
            }
        }
    }

    /// Replaced in tests, where nobody can fill in a dialog.
    var askRename: ((String, @escaping (String?) -> Void) -> Void)?

    /// Asks for a free name, offering one. A name that is taken asks again and is never written over.
    private func askNewName(for conflict: TransferConflict, in plan: TransferPlan, destination: FileSource, completion: @escaping (TransferPlan?) -> Void) {
        guard let file = plan.files.first(where: { $0.relative == conflict.relative }) else { return completion(nil) }
        let folder = PathUtil.parent(file.destination)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let names: [String]
            do {
                names = try destination.list(folder).map(\.name)
            } catch {
                DispatchQueue.main.async {
                    self?.showError(error.localizedDescription)
                    completion(nil)
                }
                return
            }
            let planned = plan.files.filter { PathUtil.parent($0.destination) == folder && !plan.skipped.contains($0.relative) }.map { ($0.destination as NSString).lastPathComponent }
            let taken = Set(names + planned)
            let offer = TransferPlan.freeName(for: conflict.source.name, taken: taken)
            DispatchQueue.main.async {
                guard let self else { return }
                let finish: (String?) -> Void = { name in
                    guard let name else { return completion(nil) }
                    if taken.contains(name) {
                        self.showToast(L10n.t("rich.existsTitle", name))
                        return self.askNewName(for: conflict, in: plan, destination: destination, completion: completion)
                    }
                    var next = plan
                    next.rename(relative: conflict.relative, to: name)
                    completion(next)
                }
                if let askRename = self.askRename { return askRename(offer, finish) }
                let alert = NSAlert()
                alert.messageText = L10n.t("conflict.renameTitle")
                alert.informativeText = conflict.relative
                let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
                field.stringValue = offer
                alert.accessoryView = field
                alert.addButton(withTitle: L10n.t("common.ok"))
                self.addCancel(to: alert)
                alert.window.initialFirstResponder = field
                self.present(alert) { button in
                    let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    finish(button == 0 && !name.isEmpty && !name.contains("/") && name != "." && name != ".." ? name : nil)
                }
            }
        }
    }

    private func launch(plan: TransferPlan, from: PanelController, to: PanelController, move: Bool) {
        let files = plan.files.filter { !plan.skipped.contains($0.relative) }
        from.clearMarks()
        if files.isEmpty && plan.directoriesToCreate.isEmpty {
            showToast(L10n.t("copy.nothing"))
            return
        }
        let parallel = [from.site, to.site].compactMap { $0?.parallel }.min() ?? 4
        let title = L10n.t(to.source.isRemote ? "queue.toServer" : "queue.toDisk", String(files.count))
        engine.start(plan: plan, title: title, source: from.source, destination: to.source, move: move, parallel: parallel)
        startQueueTimer()
    }

    // MARK: Queue

    func startQueueTimer() {
        updateQueue()
        guard queueTimer == nil else { return }
        queueTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.updateQueue() }
    }

    private func updateQueue() {
        let batches = engine.snapshots()
        let running = batches.filter { !$0.isFinished }
        cancelButton.isHidden = running.isEmpty
        clearButton.isHidden = batches.allSatisfy { !$0.isFinished }
        if batches.isEmpty {
            queueSummary.stringValue = L10n.t("queue.empty")
        } else if running.isEmpty {
            queueSummary.stringValue = L10n.t("queue.done")
        } else {
            queueSummary.stringValue = L10n.t("queue.running", String(running.count))
        }
        queueStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for batch in batches.suffix(4) {
            let name = NSTextField(labelWithString: batch.title + (batch.currentFile.isEmpty ? "" : " — " + batch.currentFile))
            name.font = AppFont.interface(12)
            name.lineBreakMode = .byTruncatingMiddle
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let bar = NSProgressIndicator()
            bar.isIndeterminate = false
            bar.minValue = 0
            bar.maxValue = 1
            bar.doubleValue = batch.isFinished ? 1 : Double(batch.doneBytes) / Double(max(1, batch.totalBytes))
            bar.controlSize = .small
            bar.style = .bar
            let state: String
            if batch.isCancelled {
                state = L10n.t("queue.cancelled")
            } else if batch.isFinished {
                state = batch.failures.isEmpty ? L10n.t("queue.finished") : L10n.t("queue.failed", String(batch.failures.count))
            } else {
                state = "\(batch.finishedFiles)/\(batch.fileCount)  \(Format.size(batch.doneBytes))"
            }
            let stateLabel = NSTextField(labelWithString: state)
            stateLabel.font = AppFont.interface(11)
            stateLabel.alignment = .right
            let row = NSStackView(views: [name, bar, stateLabel])
            row.spacing = 10
            row.translatesAutoresizingMaskIntoConstraints = false
            queueStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: queueStack.widthAnchor).isActive = true
            name.widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: 0.42).isActive = true
            stateLabel.widthAnchor.constraint(equalToConstant: 130).isActive = true
        }
        if running.isEmpty {
            queueTimer?.invalidate()
            queueTimer = nil
        }
    }

    private func batchFinished(_ snapshot: BatchSnapshot) {
        updateQueue()
        removeFinishedPackFolders()
        left.reload()
        right.reload()
        if !snapshot.failures.isEmpty && !snapshot.isCancelled {
            let shown = snapshot.failures.prefix(10).joined(separator: "\n")
            showError(shown, title: L10n.t("queue.failedTitle", String(snapshot.failures.count)))
        }
    }

    @objc private func clearFinished() {
        engine.clearFinished()
        updateQueue()
    }

    @objc private func cancelTransfers() { engine.cancelAll() }

    // MARK: Local copies of server files

    private func localCopy(of entry: FileEntry, in panel: PanelController, reuse: Bool = true, completion: @escaping (URL?) -> Void) {
        let full = panelPath(panel, entry)
        guard panel.source.isRemote else {
            completion(URL(fileURLWithPath: full))
            return
        }
        let key = "\(ObjectIdentifier(panel.source))|\(full)|\(entry.size)|\(entry.date?.timeIntervalSince1970 ?? 0)"
        if reuse, let cached = downloadCache[key] {
            completion(cached)
            return
        }
        let folder = temporaryRoot.appendingPathComponent(UUID().uuidString)
        let target = folder.appendingPathComponent(entry.name)
        let source = panel.source
        downloadQueue.async { [weak self] in
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try source.download(full, to: target) { _ in true }
                DispatchQueue.main.async {
                    self?.downloadCache[key] = target
                    completion(target)
                }
            } catch {
                DispatchQueue.main.async {
                    self?.showError(error.localizedDescription)
                    completion(nil)
                }
            }
        }
    }

    // MARK: Enter: open with the associated app, after asking

    private func applications(for entry: FileEntry, in panel: PanelController) -> (preferred: URL?, all: [URL]) {
        let workspace = NSWorkspace.shared
        if !panel.source.isRemote {
            let url = URL(fileURLWithPath: panelPath(panel, entry))
            return (workspace.urlForApplication(toOpen: url), workspace.urlsForApplications(toOpen: url))
        }
        let type = UTType(filenameExtension: (entry.name as NSString).pathExtension) ?? .data
        return (workspace.urlForApplication(toOpen: type), workspace.urlsForApplications(toOpen: type))
    }

    private func displayName(_ app: URL) -> String {
        FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    }

    private func askToOpen(_ entry: FileEntry, in panel: PanelController) {
        let found = applications(for: entry, in: panel)
        let others = found.all.filter { $0 != found.preferred }.prefix(3)
        let alert = NSAlert()
        var choices: [URL] = []
        if let preferred = found.preferred {
            alert.messageText = L10n.t("open.ask", entry.name, displayName(preferred))
            alert.addButton(withTitle: L10n.t("open.with", displayName(preferred)))
            choices.append(preferred)
        } else {
            alert.messageText = L10n.t("open.none", entry.name)
        }
        if panel.source.isRemote { alert.informativeText = L10n.t("open.remote") }
        for app in others {
            alert.addButton(withTitle: displayName(app))
            choices.append(app)
        }
        alert.addButton(withTitle: L10n.t("open.other"))
        addCancel(to: alert)

        present(alert) { [weak self] button in
            guard let self else { return }
            if button < choices.count {
                self.open(entry, in: panel, with: choices[button])
            } else if button == choices.count {
                self.chooseApplication { app in
                    if let app { self.open(entry, in: panel, with: app) }
                }
            }
        }
    }

    private func chooseApplication(completion: @escaping (URL?) -> Void) {
        guard let window else { return }
        let picker = NSOpenPanel()
        picker.directoryURL = URL(fileURLWithPath: "/Applications")
        picker.allowedContentTypes = [.application]
        picker.beginSheetModal(for: window) { response in
            completion(response == .OK ? picker.url : nil)
        }
    }

    private func open(_ entry: FileEntry, in panel: PanelController, with app: URL) {
        if panel.source.isRemote { showToast(L10n.t("status.downloading", entry.name)) }
        localCopy(of: entry, in: panel) { [weak self] url in
            guard let self, let url else { return }
            NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                DispatchQueue.main.async {
                    if let error { self.showError(error.localizedDescription) }
                    else { self.showToast(L10n.t("open.done", entry.name, self.displayName(app))) }
                }
            }
        }
    }

    // MARK: F4: chosen editor

    private var editorURL: URL? {
        get { UserDefaults.standard.string(forKey: "editorPath").map { URL(fileURLWithPath: $0) } }
        set {
            UserDefaults.standard.set(newValue?.path, forKey: "editorPath")
            updateEditorButton()
        }
    }

    /// The built-in editor unless Shift+F4 chose another program.
    private var usesBuiltInEditor: Bool {
        get { UserDefaults.standard.object(forKey: "editorBuiltIn") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "editorBuiltIn")
            updateEditorButton()
        }
    }

    private func edit(forceChoice: Bool) {
        if !forceChoice && blockedByArchive(active) { return }
        let target = active.cursorEntry.flatMap { $0.isDirectory ? nil : $0 }
        if forceChoice {
            pickEditor { [weak self] in
                if let target, let self, let panel = Optional(self.active) { self.launchEditor(target, in: panel) }
            }
        } else if let target {
            launchEditor(target, in: active)
        }
    }

    private func pickEditor(then next: @escaping () -> Void) {
        // Balmy Write doesn't say it opens plain text, so the system's list leaves it out.
        let balmy = ["/Applications/Balmy Write 2.app", "/Applications/Balmy Write.app"].map { URL(fileURLWithPath: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        let apps = balmy + NSWorkspace.shared.urlsForApplications(toOpen: UTType.plainText).filter { !balmy.contains($0) }
        let alert = NSAlert()
        alert.messageText = L10n.t("editor.title")
        alert.informativeText = L10n.t("editor.help")
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 28))
        popup.addItems(withTitles: [L10n.t("editor.builtIn")] + apps.map(displayName))
        if !usesBuiltInEditor, let current = editorURL, let index = apps.firstIndex(of: current) { popup.selectItem(at: index + 1) }
        alert.accessoryView = popup
        alert.addButton(withTitle: L10n.t("common.ok"))
        alert.addButton(withTitle: L10n.t("open.other"))
        addCancel(to: alert)
        present(alert) { [weak self] button in
            guard let self else { return }
            if button == 0, popup.indexOfSelectedItem == 0 {
                self.usesBuiltInEditor = true
                next()
            } else if button == 0, popup.indexOfSelectedItem > 0 {
                self.editorURL = apps[popup.indexOfSelectedItem - 1]
                self.usesBuiltInEditor = false
                next()
            } else if button == 1 {
                self.chooseApplication { app in
                    if let app {
                        self.editorURL = app
                        self.usesBuiltInEditor = false
                        next()
                    }
                }
            }
        }
    }

    private func launchEditor(_ entry: FileEntry, in panel: PanelController) {
        if usesBuiltInEditor {
            openBuiltInEditor(entry, in: panel)
        } else if let editor = editorURL {
            launch(entry, in: panel, with: editor)
        }
    }

    /// Opens the built-in editor, or the file's own app when the file isn't text.
    private func openBuiltInEditor(_ entry: FileEntry, in panel: PanelController) {
        let path = panelPath(panel, entry)
        let remoteSource = panel.source.isRemote ? panel.source : nil
        if let open = EditorWindowController.existing(path: path, source: remoteSource) {
            open.showWindow(nil)
            return
        }
        if isImage(entry.name) {
            launchWithAssociatedApp(entry, in: panel)
            return
        }
        if SheetEditorController.isSheet(entry.name) {
            return openSheet(entry, in: panel)
        }
        if DocumentImport.isImportable(entry.name) {
            return openWordFile(entry, in: panel)
        }
        if entry.size > EditorWindowController.sizeLimit {
            showToast(L10n.t("edit.tooBig", entry.name))
            return
        }
        if remoteSource != nil { showToast(L10n.t("status.downloading", entry.name)) }
        let target = EditorWindowController.Target(name: entry.name, path: path, source: remoteSource, queue: downloadQueue)
        localCopy(of: entry, in: panel, reuse: false) { [weak self, weak panel] url in
            guard let self, let panel, let url else { return }
            self.downloadQueue.async { [weak self, weak panel] in
                let read = Result { try Data(contentsOf: url) }
                let document = (try? read.get()).flatMap(EditorDocument.decode)
                let stamp = EditorWindowController.currentStamp(of: target)
                DispatchQueue.main.async {
                    guard let self, let panel else { return }
                    if case .failure(let error) = read {
                        self.showError(error.localizedDescription)
                    } else if let document {
                        let editor = EditorWindowController(target: target, document: document, stamp: stamp)
                        editor.onSaved = { [weak panel] in panel?.reload() }
                        editor.onOpenVisual = { [weak self, weak panel, weak editor] target, file, stamp in
                            guard let self, let panel else { return }
                            if !RichEditorController.isMarkdownName(target.name), RichDocument.containsServerCode(file.text) {
                                self.showToast(L10n.t("rich.hasCode", target.name))
                                return
                            }
                            editor?.close()
                            RichEditorController(target: target, file: file, stamp: stamp, folder: PathUtil.parent(target.path), source: target.source, queue: target.queue).configured(by: self, panel: panel).showWindow(nil)
                        }
                        editor.onMessage = { [weak self] in self?.showToast($0) }
                        editor.showWindow(nil)
                    } else {
                        self.launchWithAssociatedApp(entry, in: panel)
                    }
                }
            }
        }
    }

    private func launchWithAssociatedApp(_ entry: FileEntry, in panel: PanelController) {
        let probe = URL(fileURLWithPath: "/tmp").appendingPathComponent(entry.name)
        let type = UTType(filenameExtension: probe.pathExtension)
        if let type, let app = NSWorkspace.shared.urlForApplication(toOpen: type) {
            launch(entry, in: panel, with: app)
        } else {
            showToast(L10n.t("edit.notText", entry.name))
        }
    }

    private func launch(_ entry: FileEntry, in panel: PanelController, with editor: URL) {
        let remote = panel.source.isRemote
        if remote { showToast(L10n.t("status.downloading", entry.name)) }
        let remotePath = panelPath(panel, entry)
        let source = panel.source
        // Always a fresh copy, so edits start from what is on the server now.
        localCopy(of: entry, in: panel, reuse: false) { [weak self] url in
            guard let self, let url else { return }
            NSWorkspace.shared.open([url], withApplicationAt: editor, configuration: NSWorkspace.OpenConfiguration()) { _, error in
                DispatchQueue.main.async {
                    if let error {
                        self.showError(error.localizedDescription)
                        return
                    }
                    self.showToast(L10n.t(remote ? "editor.openedRemote" : "editor.opened", entry.name, self.displayName(editor)))
                    if remote { self.watch(url: url, remotePath: remotePath, source: source, panel: panel) }
                }
            }
        }
    }

    /// Saving in the editor uploads the file back to the server while this window stays open.
    private func watch(url: URL, remotePath: String, source: FileSource, panel: PanelController) {
        editWatches.append(EditWatch(url: url, remotePath: remotePath, source: source, panel: panel))
        guard editTimer == nil else { return }
        editTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.checkEdits() }
    }

    private func checkEdits() {
        for watch in editWatches {
            guard let date = MainWindowController.modificationDate(watch.url), date != watch.lastChange else { continue }
            watch.lastChange = date
            let name = watch.url.lastPathComponent
            downloadQueue.async { [weak self] in
                do {
                    try watch.source.upload(watch.url, to: watch.remotePath) { _ in true }
                    DispatchQueue.main.async {
                        self?.showToast(L10n.t("editor.uploaded", name))
                        watch.panel.reload()
                    }
                } catch {
                    DispatchQueue.main.async {
                        self?.showError(L10n.t("editor.uploadFailed", name, error.localizedDescription))
                    }
                }
            }
        }
    }

    // MARK: F2: same folder in both panels

    @objc func mirrorClicked(_ sender: Any?) { mirrorPanel() }

    /// The other panel opens what the active one shows, on the same connection.
    func mirrorPanel() {
        let from = active
        let to = from === left ? right : left
        if from.isInArchive {
            showToast(L10n.t("mirror.archive"))
            return
        }
        to.connect(site: from.site, source: from.source, path: from.path) { [weak self] error in
            if let error { self?.showError(error.localizedDescription) }
        }
    }

    // MARK: Option+F3: compare files

    /// Replaced in tests, which read what would be shown.
    var onCompared: ((CompareWindowController) -> Void)?
    static let compareLimit = 32 << 20

    @objc func compareClicked(_ sender: Any?) { compareFiles() }

    /// Two marked files, or the file at the cursor and its namesake (or else the cursor) in the other panel.
    func comparePair() -> (first: (FileEntry, PanelController), second: (FileEntry, PanelController))? {
        let here = active
        let there = here === left ? right : left
        let marked = here.selection.filter { !$0.isDirectory }
        if here.marked.count == 2, marked.count == 2 { return ((marked[0], here), (marked[1], here)) }
        guard let entry = here.cursorEntry, !entry.isDirectory else { return nil }
        let other = there.rows.first { $0.name == entry.name && !$0.isDirectory } ?? there.cursorEntry
        guard let other, !other.isDirectory else { return nil }
        return here === left ? ((entry, here), (other, there)) : ((other, there), (entry, here))
    }

    func compareFiles() {
        guard let pair = comparePair() else {
            showToast(L10n.t("compare.choose"))
            return
        }
        localCopy(of: pair.first.0, in: pair.first.1) { [weak self] firstURL in
            guard let self, let firstURL else { return }
            self.localCopy(of: pair.second.0, in: pair.second.1) { [weak self] secondURL in
                guard let self, let secondURL else { return }
                let firstName = self.panelPath(pair.first.1, pair.first.0), secondName = self.panelPath(pair.second.1, pair.second.0)
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    let result = Self.compareContents(firstURL, secondURL)
                    DispatchQueue.main.async {
                        guard let self else { return }
                        switch result {
                        case .failed(let message): self.showError(message)
                        case .binary(let message):
                            // Without a window to show them in, the toast says which file is newer.
                            let (a, b) = (pair.first.0, pair.second.0)
                            var text = message
                            switch CompareWindowController.age(of: a.date, against: b.date) {
                            case .newer: text += " " + L10n.t("compare.newerFile", firstName)
                            case .older: text += " " + L10n.t("compare.newerFile", secondName)
                            case .same: text += " " + L10n.t("compare.sameDate") + "."
                            case .unknown: break
                            }
                            self.showToast(text)
                        case .text(let a, let b, let differ):
                            let window = CompareWindowController(left: .init(title: firstName, text: a, size: pair.first.0.size, date: pair.first.0.date), right: .init(title: secondName, text: b, size: pair.second.0.size, date: pair.second.0.date), bytesDiffer: differ)
                            window.showWindow(nil)
                            self.onCompared?(window)
                        }
                    }
                }
            }
        }
    }

    private enum CompareResult {
        case text(String, String, differ: Bool)
        case binary(String)
        case failed(String)
    }

    private static func compareContents(_ first: URL, _ second: URL) -> CompareResult {
        func size(_ url: URL) -> Int { ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.intValue ?? 0 }
        let sizes = (size(first), size(second))
        if max(sizes.0, sizes.1) > compareLimit { return bytes(first, second, sizes) }
        do {
            let a = try Data(contentsOf: first), b = try Data(contentsOf: second)
            guard let textA = EditorDocument.decode(a), let textB = EditorDocument.decode(b) else { return bytes(first, second, sizes) }
            return .text(textA.text, textB.text, differ: a != b)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// For pictures, programs and anything too long to lay out: only whether the bytes match, and where they stop.
    private static func bytes(_ first: URL, _ second: URL, _ sizes: (Int, Int)) -> CompareResult {
        guard let a = try? FileHandle(forReadingFrom: first), let b = try? FileHandle(forReadingFrom: second) else { return .failed(L10n.t("compare.cannotRead")) }
        defer {
            try? a.close()
            try? b.close()
        }
        var offset = 0
        while true {
            let partA = (try? a.read(upToCount: 1 << 20)) ?? Data()
            let partB = (try? b.read(upToCount: 1 << 20)) ?? Data()
            if partA.isEmpty && partB.isEmpty { return .binary(L10n.t("compare.bytesSame", Format.size(Int64(sizes.0)))) }
            if partA != partB {
                let place = zip(partA, partB).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(partA.count, partB.count)
                return .binary(L10n.t("compare.bytesDiffer", String(offset + place + 1), Format.size(Int64(sizes.0)), Format.size(Int64(sizes.1))))
            }
            offset += partA.count
        }
    }

    // MARK: Path box

    /// Keeps showing where the active panel is, except while something is being typed there.
    /// The file under the cursor is added at the end, so the box holds its full path.
    func showActivePath() {
        guard pathField.currentEditor() == nil else { return }
        let panel = active
        if let entry = panel.cursorEntry, entry.name != ".." {
            pathField.stringValue = PathUtil.join(panel.path, entry.name)
        } else {
            pathField.stringValue = panel.path
        }
    }

    /// ⌘L: the cursor goes to the path box with the path selected, ready to paste over.
    @objc func focusPathField(_ sender: Any?) {
        window?.makeFirstResponder(pathField)
        pathField.currentEditor()?.selectAll(nil)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === pathField else { return false }
        let panel = active
        if selector == #selector(NSResponder.insertNewline(_:)) {
            let typed = pathField.stringValue
            activate(panel)
            goTo(typed, in: panel)
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            activate(panel)
            showActivePath()
            return true
        }
        return false
    }

    // MARK: Sorting

    @objc func sortByName(_ sender: Any?) { active.sort(by: "name") }
    @objc func sortBySize(_ sender: Any?) { active.sort(by: "size") }
    @objc func sortByDate(_ sender: Any?) { active.sort(by: "date") }
    @objc func sortByRecent(_ sender: Any?) { active.sort(by: "recent") }
    @objc func sortByExtension(_ sender: Any?) { active.sort(by: "ext") }

    /// Opens a folder in `panel`, or the folder of a file with the file selected. A relative path starts at the panel's folder.
    func goTo(_ typed: String, in panel: PanelController) {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard var path = GoToPath.clean(typed, home: home) else { return }
        if !path.hasPrefix("/") { path = PathUtil.join(panel.path, path) }
        if panel.isInArchive { panel.leaveArchive() }
        let source = panel.source
        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak panel] in
            var folder = path
            var select: String?
            if (try? source.list(path)) == nil {
                // Not a folder that can be listed. It may be a file, which is found through its parent.
                let parent = PathUtil.parent(path), name = (path as NSString).lastPathComponent
                if (try? source.list(parent))?.contains(where: { $0.name == name && !$0.isDirectory }) == true {
                    folder = parent
                    select = name
                }
            }
            DispatchQueue.main.async {
                panel?.load(path: folder, select: select) { error in
                    if error != nil { self?.showError(L10n.t("goTo.notFound", path)) }
                }
            }
        }
    }

    // MARK: F12: Finder

    /// Replaced in tests, where Finder would open.
    var revealInFinder: (([URL]) -> Void)?

    @objc func finderClicked(_ sender: Any?) { showInFinder() }

    /// Opens the active folder in Finder with the marked files, or the file at the cursor, selected.
    func showInFinder() {
        let panel = active
        guard !panel.source.isRemote, !panel.isInArchive else {
            showToast(L10n.t("finder.notLocal"))
            return
        }
        let folder = URL(fileURLWithPath: panel.path, isDirectory: true)
        let picked = panel.selection.map { folder.appendingPathComponent($0.name) }
        let urls = picked.isEmpty ? [folder] : picked
        if let revealInFinder { return revealInFinder(urls) }
        if picked.isEmpty {
            NSWorkspace.shared.open(folder)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }

    // MARK: F11: share

    /// Replaced in tests, where a sharing menu would wait for a click.
    var presentShare: (([URL]) -> Void)?
    var functionButtonKeys: [String] { functionButtons.map(\.0) }

    @objc func shareClicked(_ sender: Any?) { shareFiles() }

    /// Marked files, or the one under the cursor. Files on a server are downloaded first.
    /// F11, or the Share button of the ⌥F3 pane, which shares only the file under the cursor.
    func shareFiles(from anchor: NSView? = nil, onlyCursor: Bool = false) {
        let panel = active
        let picked = onlyCursor ? panel.cursorEntry.map { $0.name == ".." ? [] : [$0] } ?? [] : panel.selection
        let files = panel.source.isRemote ? picked.filter { !$0.isDirectory } : picked
        guard !files.isEmpty else {
            showToast(L10n.t(picked.isEmpty ? "share.nothing" : "share.noRemoteFolders"))
            return
        }
        if panel.source.isRemote { showToast(L10n.t("status.downloading", files.count == 1 ? files[0].name : String(files.count))) }
        var urls: [URL] = []
        func next(_ remaining: ArraySlice<FileEntry>) {
            guard let entry = remaining.first else {
                present(share: urls, from: anchor)
                return
            }
            localCopy(of: entry, in: panel) { url in
                // A failed download has already shown its error, and nothing half done gets shared.
                guard let url else { return }
                urls.append(url)
                next(remaining.dropFirst())
            }
        }
        next(files[...])
    }

    private func present(share urls: [URL], from chosen: NSView? = nil) {
        if let presentShare {
            presentShare(urls)
            return
        }
        guard let anchor = chosen ?? functionButtons.first(where: { $0.0 == "F11" })?.2 else { return }
        NSSharingServicePicker(items: urls).show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    // MARK: F10: writing editor

    /// Opens the HTML file under the cursor, or a new document in the active folder.
    func openWriter() {
        let panel = active
        if blockedByArchive(panel) { return }
        let source = panel.source.isRemote ? panel.source : nil
        let queue = downloadQueue
        guard let entry = panel.cursorEntry, !entry.isDirectory, ["html", "htm", "md", "markdown", "mdown", "mkd"].contains((entry.name as NSString).pathExtension.lowercased()) else {
            RichEditorController(target: nil, file: nil, stamp: nil, folder: panel.path, source: source, queue: queue).configured(by: self, panel: panel).showWindow(nil)
            return
        }
        let path = panelPath(panel, entry)
        if let open = RichEditorController.existing(path: path, source: source) {
            open.showWindow(nil)
            return
        }
        if entry.size > EditorWindowController.sizeLimit {
            showToast(L10n.t("edit.tooBig", entry.name))
            return
        }
        if source != nil { showToast(L10n.t("status.downloading", entry.name)) }
        let target = EditorWindowController.Target(name: entry.name, path: path, source: source, queue: queue)
        localCopy(of: entry, in: panel, reuse: false) { [weak self, weak panel] url in
            guard let self, let panel, let url else { return }
            queue.async { [weak self, weak panel] in
                let file = (try? Data(contentsOf: url)).flatMap(EditorDocument.decode)
                let stamp = EditorWindowController.currentStamp(of: target)
                DispatchQueue.main.async {
                    guard let self, let panel else { return }
                    guard let file else {
                        self.showToast(L10n.t("edit.notText", entry.name))
                        return
                    }
                    if !RichEditorController.isMarkdownName(entry.name), RichDocument.containsServerCode(file.text) {
                        self.showToast(L10n.t("rich.hasCode", entry.name))
                        return
                    }
                    self.toast.isHidden = true
                    RichEditorController(target: target, file: file, stamp: stamp, folder: PathUtil.parent(path), source: source, queue: queue).configured(by: self, panel: panel).showWindow(nil)
                }
            }
        }
    }

    // MARK: F3: preview

    private func isImage(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        if ext == "svg" || ext == "pdf" { return true }
        return UTType(filenameExtension: ext)?.conforms(to: .image) ?? false
    }

    private func showPreview() {
        let panel = active
        guard let entry = panel.cursorEntry, !entry.isDirectory else { return }
        if isImage(entry.name) {
            showImages(start: entry, in: panel)
        } else if DocumentPreviewController.isDocument(entry.name) {
            showDocument(start: entry, in: panel)
        } else if MediaViewerController.isMedia(entry.name) {
            showMedia(start: entry, in: panel)
        } else {
            showText(entry, in: panel)
        }
    }

    private func showImages(start entry: FileEntry, in panel: PanelController) {
        let images = panel.rows.filter { !$0.isDirectory && isImage($0.name) }
        guard let index = images.firstIndex(where: { $0.name == entry.name }) else { return }
        let items = images.map { image in
            ViewerItem(name: image.name, size: image.size, localFolder: panel.source.isRemote ? nil : panel.path, displayPath: viewerPath(image, in: panel)) { [weak self, weak panel] done in
                guard let self, let panel else { done(nil); return }
                self.localCopy(of: image, in: panel, completion: done)
            }
        }
        let viewer = ImageViewerController(items: items, start: index)
        viewer.onSaved = { [weak self] in self?.refreshPanels(nil) }
        viewer.onIndexChange = { [weak panel] name in panel?.select(name: name) }
        viewer.onEdit = { [weak self, weak panel] position in
            guard let self, let panel else { return }
            let target = images[position]
            self.launchEditor(target, in: panel)
        }
        track(viewer) { viewer.onClosed = $0 }
    }

    private func showMedia(start entry: FileEntry, in panel: PanelController) {
        let media = panel.rows.filter { !$0.isDirectory && MediaViewerController.isMedia($0.name) }
        guard let index = media.firstIndex(where: { $0.name == entry.name }) else { return }
        let items = media.map { file in
            ViewerItem(name: file.name, size: file.size, localFolder: panel.source.isRemote ? nil : panel.path, displayPath: viewerPath(file, in: panel)) { [weak self, weak panel] done in
                guard let self, let panel else { done(nil); return }
                if panel.source.isRemote { self.showToast(L10n.t("status.downloading", file.name)) }
                self.localCopy(of: file, in: panel, completion: done)
            }
        }
        let viewer = MediaViewerController(items: items, start: index)
        viewer.onSaved = { [weak self] in self?.refreshPanels(nil) }
        viewer.onIndexChange = { [weak panel] name in panel?.select(name: name) }
        track(viewer) { viewer.onClosed = $0 }
    }

    private func showDocument(start entry: FileEntry, in panel: PanelController) {
        let documents = panel.rows.filter { !$0.isDirectory && DocumentPreviewController.isDocument($0.name) }
        guard let index = documents.firstIndex(where: { $0.name == entry.name }) else { return }
        let items = documents.map { file in
            ViewerItem(name: file.name, size: file.size, localFolder: panel.source.isRemote ? nil : panel.path, displayPath: viewerPath(file, in: panel)) { [weak self, weak panel] done in
                guard let self, let panel else { done(nil); return }
                if panel.source.isRemote { self.showToast(L10n.t("status.downloading", file.name)) }
                self.localCopy(of: file, in: panel, completion: done)
            }
        }
        let viewer = DocumentPreviewController(items: items, start: index)
        viewer.onIndexChange = { [weak panel] name in panel?.select(name: name) }
        track(viewer) { viewer.onClosed = $0 }
    }

    private func showText(_ entry: FileEntry, in panel: PanelController) {
        if panel.source.isRemote { showToast(L10n.t("status.downloading", entry.name)) }
        localCopy(of: entry, in: panel) { [weak self, weak panel] url in
            guard let self, let panel, let url else { return }
            guard let text = TextViewerController.readText(url) else {
                self.showToast(L10n.t("preview.none", entry.name))
                return
            }
            let detail = Format.size(entry.size) + (panel.source.isRemote ? " · " + L10n.t("preview.fromServer") : "")
            let page = TextViewerController.pageHTML(fileName: entry.name, text: text).map {
                TextViewerController.PageView(html: $0, folder: panel.path, source: panel.source.isRemote ? panel.source : nil, queue: self.downloadQueue)
            }
            let viewer = TextViewerController(name: entry.name, detail: detail, text: text, pageView: page, path: self.viewerPath(entry, in: panel), fileURL: url)
            viewer.onEdit = { [weak self, weak panel] in
                guard let self, let panel else { return }
                self.launchEditor(entry, in: panel)
            }
            self.track(viewer) { viewer.onClosed = $0 }
        }
    }

    /// The path shown in a preview window: the whole path, with the server's name in front on a server.
    func viewerPath(_ entry: FileEntry, in panel: PanelController) -> String {
        let path = PathUtil.join(panel.path, entry.name)
        guard let site = panel.site else { return path }
        return "\(site.name) · \(path)"
    }

    private func track(_ viewer: NSWindowController, setClosed: (@escaping () -> Void) -> Void) {
        viewers.append(viewer)
        setClosed { [weak self, weak viewer] in
            self?.viewers.removeAll { $0 === viewer }
        }
        viewer.showWindow(nil)
    }

    // MARK: F2: size

    private func showInfo() { toggleSidePane(.info) }

    private func openFinderInfo(_ path: String) {
        let escaped = path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let source = """
        tell application "Finder"
            activate
            open information window of (POSIX file "\(escaped)" as alias)
        end tell
        """
        var failure: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&failure)
        if let message = failure?[NSAppleScript.errorMessage] as? String { showError(message) }
    }

    // MARK: F7, F8, Shift+F6

    func askForName(title: String, value: String, confirm: String, completion: @escaping (String) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.stringValue = value
        alert.accessoryView = field
        alert.addButton(withTitle: confirm)
        addCancel(to: alert)
        alert.window.initialFirstResponder = field
        present(alert) { button in
            let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if button == 0, !name.isEmpty, !name.contains("/") { completion(name) }
        }
    }

    func run(_ panel: PanelController, select: String? = nil, work: @escaping () throws -> Void) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                try work()
                DispatchQueue.main.async { panel.load(path: panel.path, select: select) }
            } catch {
                DispatchQueue.main.async {
                    self?.showError(error.localizedDescription)
                    panel.reload()
                }
            }
        }
    }

    /// Replaced in tests, where nobody can fill in a dialog.
    var askNewFile: ((@escaping (String, NewFileKind) -> Void) -> Void)?

    @objc func newFileClicked(_ sender: Any?) { makeFile() }

    /// Shift+F7: makes the file, never over an existing one, and opens it in the editor.
    func makeFile() {
        let panel = active
        if blockedByArchive(panel) { return }
        let create: (String, NewFileKind) -> Void = { [weak self] typed, kind in
            guard let self else { return }
            guard let name = kind.fileName(typed: typed) else {
                self.showToast(L10n.t("newFile.badName"))
                return
            }
            self.create(name: name, kind: kind, in: panel)
        }
        if let askNewFile { return askNewFile(create) }
        let alert = NSAlert()
        alert.messageText = L10n.t("newFile.title")
        let field = NSTextField(frame: NSRect(x: 0, y: 30, width: 320, height: 24))
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 320, height: 24), pullsDown: false)
        NewFileKind.allCases.forEach { popup.addItem(withTitle: L10n.t("newFile.\($0.rawValue)")) }
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 56))
        holder.addSubview(field)
        holder.addSubview(popup)
        alert.accessoryView = holder
        alert.addButton(withTitle: L10n.t("mkdir.confirm"))
        addCancel(to: alert)
        alert.window.initialFirstResponder = field
        present(alert) { button in
            if button == 0 { create(field.stringValue, NewFileKind.allCases[popup.indexOfSelectedItem]) }
        }
    }

    private func create(name: String, kind: NewFileKind, in panel: PanelController) {
        let path = PathUtil.join(panel.path, name)
        let folder = panel.path
        let source = panel.source
        let content = Data(kind.content(title: (name as NSString).deletingPathExtension).utf8)
        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak panel] in
            var failure: String?
            do {
                if (try source.list(folder)).contains(where: { $0.name == name }) {
                    failure = L10n.t("rich.existsTitle", name)
                } else if source.isRemote {
                    let holder = FileManager.default.temporaryDirectory.appendingPathComponent("macdows-new-\(UUID().uuidString)")
                    try FileManager.default.createDirectory(at: holder, withIntermediateDirectories: true)
                    defer { try? FileManager.default.removeItem(at: holder) }
                    let file = holder.appendingPathComponent(name)
                    try content.write(to: file)
                    try source.upload(file, to: path) { _ in true }
                } else {
                    try content.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
                }
            } catch {
                failure = error.localizedDescription
            }
            DispatchQueue.main.async {
                guard let self, let panel else { return }
                if let failure {
                    self.showError(failure)
                    return
                }
                panel.load(path: folder, select: name) { [weak self, weak panel] error in
                    guard let self, let panel, error == nil, panel.cursorEntry?.name == name else { return }
                    if panel === self.active { self.edit(forceChoice: false) }
                }
            }
        }
    }

    private func makeFolder() {
        let panel = active
        if blockedByArchive(panel) { return }
        askForName(title: L10n.t("mkdir.title"), value: "", confirm: L10n.t("mkdir.confirm")) { [weak self] name in
            let path = PathUtil.join(panel.path, name)
            let source = panel.source
            self?.run(panel, select: name) { try source.makeDirectory(path) }
        }
    }

    private func renameCursor() {
        let panel = active
        if blockedByArchive(panel) { return }
        guard let entry = panel.cursorEntry, entry.name != ".." else { return }
        askForName(title: L10n.t("rename.title"), value: entry.name, confirm: L10n.t("rename.confirm")) { [weak self] name in
            self?.rename(entry, to: name, in: panel)
        }
    }

    /// Never over another file: a name already taken is refused.
    func rename(_ entry: FileEntry, to name: String, in panel: PanelController) {
        if blockedByArchive(panel) { return }
        if name.lowercased() != entry.name.lowercased(), panel.rows.contains(where: { $0.name.lowercased() == name.lowercased() }) {
            showError(L10n.t("rich.existsTitle", name))
            return
        }
        let source = panel.source
        let from = PathUtil.join(panel.path, entry.name)
        let to = PathUtil.join(panel.path, name)
        run(panel, select: name) { try source.rename(from: from, to: to) }
    }

    private func deleteSelection() {
        let panel = active
        if blockedByArchive(panel) { return }
        let selection = panel.selection
        guard !selection.isEmpty else { return }
        let remote = panel.source.isRemote
        let alert = NSAlert()
        alert.alertStyle = remote ? .critical : .warning
        alert.messageText = L10n.t(remote ? "delete.titleRemote" : "delete.titleLocal", String(selection.count))
        var names = selection.prefix(8).map(\.name).joined(separator: "\n")
        if selection.count > 8 { names += "\n" + L10n.t("copy.more", String(selection.count - 8)) }
        alert.informativeText = names + (remote ? "\n\n" + L10n.t("delete.permanent") : "")
        let confirm = alert.addButton(withTitle: L10n.t(remote ? "delete.confirmRemote" : "delete.confirmLocal"))
        addCancel(to: alert)
        // Deleting on a server cannot be undone, so Return must not do it.
        if remote { confirm.keyEquivalent = "" }
        present(alert) { [weak self] button in
            guard button == 0 else { return }
            let source = panel.source
            let directory = panel.path
            self?.run(panel) {
                for entry in selection {
                    let path = PathUtil.join(directory, entry.name)
                    if let local = source as? LocalSource {
                        try local.trash(path)
                    } else {
                        try source.removeTree(path, isDirectory: entry.isDirectory && !entry.isSymlink)
                    }
                }
            }
        }
    }

    // MARK: F9: Terminal

    // MARK: Bottom terminal

    private static let defaultTerminalHeight: CGFloat = 260
    private static let minimumTerminalHeight: CGFloat = 110

    var terminalIsFocused: Bool {
        guard let view = terminalPane.current?.view, !terminalPane.isHidden else { return false }
        return window?.firstResponder === view
    }

    /// Target for a panel. FTP has none, because it has no shell.
    private func terminalTarget(for panel: PanelController) -> TerminalTarget? {
        if panel.isInArchive { return nil }
        guard let site = panel.site else { return .local }
        return site.proto == .ssh ? .site(site.id) : nil
    }

    /// Shows the panel's session, starting one if needed. Returns nil for FTP panels.
    @discardableResult
    private func presentTerminal(for panel: PanelController, restart: Bool = false) -> TerminalSession? {
        guard let target = terminalTarget(for: panel) else { return nil }
        let title = panel.site?.name ?? L10n.t("panel.local")
        return terminalPane.show(target: target, title: title, directory: panel.path, restart: restart) { session in
            if let client = panel.source as? SSHClient {
                session.startSSH(client.shellInvocation(directory: panel.path))
            } else {
                session.startLocal()
            }
        }
    }

    private func openTerminalPane() {
        guard terminalPane.isHidden else { return }
        let saved = CGFloat(UserDefaults.standard.double(forKey: "terminalHeight"))
        terminalHeight.constant = clampedTerminalHeight(saved > 0 ? saved : Self.defaultTerminalHeight)
        terminalGap.constant = 6
        terminalPane.isHidden = false
    }

    private func hideTerminal() {
        let hadFocus = terminalIsFocused
        terminalPane.isHidden = true
        terminalHeight.constant = 0
        terminalGap.constant = 0
        // The session keeps running, and F9 brings it back.
        if hadFocus || window?.firstResponder === window { activate(active) }
    }

    /// F9: open the terminal for the active panel, in that panel's folder, and move the keyboard into it.
    private func showTerminal() {
        guard terminalTarget(for: active) != nil else {
            if terminalPane.current == nil || terminalPane.isHidden {
                showToast(L10n.t("terminal.noShell"))
            } else if let view = terminalPane.current?.view {
                window?.makeFirstResponder(view)
            }
            return
        }
        openTerminalPane()
        terminalIsPinned = false
        guard let session = presentTerminal(for: active, restart: true) else { return }
        session.changeDirectory(active.path)
        window?.makeFirstResponder(session.view)
    }

    // MARK: Option+F9: saved SSH connections

    private var terminalClients: [UUID: SSHClient] = [:]
    /// A connection picked from the list stays on screen while you work in the panels, until F9.
    private var terminalIsPinned = false

    /// Saved SSH servers, the local shell, and a way to the server list.
    /// Option+F9: the saved servers, to browse in the active panel. The terminal has its own list on Option+F10.
    /// ⌥F9: the FTP, FTPS and SFTP servers, for a panel. SSH terminals are kept apart, in the ⌥F10 list.
    func ftpMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let sites = store.load().filter { !$0.host.isEmpty }
        for (index, site) in sites.enumerated() {
            var details = ["\(site.proto.badge)  " + (site.user.isEmpty ? site.host : "\(site.user)@\(site.host)")]
            if let key = site.keyFile, !key.isEmpty { details.append("🔑 " + (key as NSString).lastPathComponent) }
            if let hop = sites.first(where: { $0.id == site.jumpSiteID }) { details.append("→ " + hop.name) }
            let item = NSMenuItem(title: "\(site.name)    \(details.joined(separator: "  "))", action: #selector(ftpMenuChosen(_:)), keyEquivalent: index < 9 ? String(index + 1) : "")
            item.keyEquivalentModifierMask = []
            item.target = self
            item.representedObject = site.id
            item.state = active.site?.id == site.id ? .on : .off
            menu.addItem(item)
        }
        if sites.isEmpty {
            let empty = NSMenuItem(title: L10n.t("ftp.empty"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        menu.addItem(.separator())
        let disk = NSMenuItem(title: L10n.t("ftp.local"), action: #selector(ftpLocalChosen), keyEquivalent: "")
        disk.target = self
        disk.state = active.site == nil && !active.isInArchive ? .on : .off
        menu.addItem(disk)
        let manage = NSMenuItem(title: L10n.t("ftp.manage"), action: #selector(showSiteManager(_:)), keyEquivalent: "")
        manage.target = self
        menu.addItem(manage)
        return menu
    }

    @objc func showFTPMenu(_ sender: Any?) {
        guard window?.attachedSheet == nil else { return }
        let view = active.view
        ftpMenu().popUp(positioning: nil, at: NSPoint(x: 24, y: view.bounds.height - 40), in: view)
    }

    @objc private func ftpMenuChosen(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID, let site = store.load().first(where: { $0.id == id }) else { return }
        connectPanel(to: site)
    }

    /// Shows a saved server's files in the active panel.
    private func connectPanel(to site: Site) {
        let id = site.id
        let panel = active
        showToast(L10n.t("sites.connecting", site.name))
        let source = SourceFactory.make(site: site, password: store.password(for: id))
        panel.connect(site: site, source: source, path: site.path) { [weak self, weak panel] error in
            guard let self, let panel else { return }
            if let error {
                self.showError(error.localizedDescription, title: L10n.t("sites.connectFailed", site.name))
            } else {
                self.toast.isHidden = true
                self.activate(panel)
            }
        }
    }

    @objc private func ftpLocalChosen() {
        let panel = active
        panel.connect(site: nil, source: LocalSource(), path: FileManager.default.homeDirectoryForCurrentUser.path)
        activate(panel)
    }

    /// Option+F10: the saved SSH connections, kept apart from the FTP, FTPS and SFTP servers. A choice opens a terminal
    /// for it in a window beside this one, connected at once. New connections are added from here too.
    func terminalMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let connections = sshStore.load().filter(\.canOpen)
        for (index, connection) in connections.enumerated() {
            let running = terminalWindows.contains { $0.connection.id == connection.id && $0.isRunning }
            var details = [connection.detail]
            if let key = connection.keyFile, !key.isEmpty { details.append("🔑 " + (key as NSString).lastPathComponent) }
            if let hop = connections.first(where: { $0.id == connection.jumpID }) { details.append("→ " + hop.name) }
            let item = NSMenuItem(title: "\(connection.name)    \(details.joined(separator: "  "))", action: #selector(sshMenuChosen(_:)), keyEquivalent: index < 9 ? String(index + 1) : "")
            item.keyEquivalentModifierMask = []
            item.target = self
            item.representedObject = connection.id
            item.state = running ? .on : .off
            menu.addItem(item)
        }
        if connections.isEmpty {
            let empty = NSMenuItem(title: L10n.t("ssh.empty"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        menu.addItem(.separator())
        let add = NSMenuItem(title: L10n.t("ssh.new"), action: #selector(newSSHConnectionClicked(_:)), keyEquivalent: "")
        add.target = self
        menu.addItem(add)
        let manage = NSMenuItem(title: L10n.t("ssh.manage"), action: #selector(manageSSHClicked(_:)), keyEquivalent: "")
        manage.target = self
        menu.addItem(manage)
        menu.addItem(.separator())
        let local = NSMenuItem(title: L10n.t("ssh.local"), action: #selector(sshLocalChosen), keyEquivalent: "")
        local.target = self
        local.state = terminalPane.runningSession(for: .local) != nil ? .on : .off
        menu.addItem(local)
        return menu
    }

    @objc func showTerminalMenu(_ sender: Any?) {
        guard window?.attachedSheet == nil else { return }
        let view = active.view
        terminalMenu().popUp(positioning: nil, at: NSPoint(x: 24, y: view.bounds.height - 40), in: view)
    }

    @objc private func sshMenuChosen(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID, let connection = sshStore.load().first(where: { $0.id == id }) else { return }
        openSSHWindow(connection)
    }

    @objc func manageSSHClicked(_ sender: Any?) { openSSHManager(selecting: nil, startNew: false) }
    @objc func newSSHConnectionClicked(_ sender: Any?) { openSSHManager(selecting: nil, startNew: true) }

    private var sshManager: SSHManagerController?

    /// The window where SSH connections are added, edited and deleted.
    func openSSHManager(selecting id: UUID?, startNew: Bool) {
        guard let window, window.attachedSheet == nil else { return }
        let manager = SSHManagerController(store: sshStore, selecting: id, startNew: startNew)
        sshManager = manager
        manager.onFinish = { [weak self] result in
            self?.sshManager = nil
            if case .connect(let connection) = result { self?.openSSHWindow(connection) }
        }
        if let sheet = manager.window { window.beginSheet(sheet) }
    }

    let sshStore = SSHStore()

    /// The terminal windows opened from the list. Each is a window of its own, placed beside this one.
    private(set) var terminalWindows: [TerminalWindowController] = []

    /// Opens a shell in a new window beside this one and connects at once. A connection that is already open
    /// is brought forward instead, unless `forceNew` asks for a second window on it.
    func openSSHWindow(_ connection: SSHConnection, forceNew: Bool = false) {
        if !forceNew, let open = terminalWindows.first(where: { $0.connection.id == connection.id && $0.isRunning }) {
            open.focus()
            return
        }
        guard let main = window else { return }
        let screen = (main.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = DockPlacer.frame(main: main.frame, others: terminalWindows.compactMap { $0.window?.frame }, screen: screen)
        let controller = TerminalWindowController(connection: connection, frame: frame) { session in
            if let command = connection.terminalCommand {
                session.startCommand(command)
                return
            }
            // Built anew for each start, so changes in the list apply. Kept because the shell uses its password helper.
            let client = SSHClient(site: connection.site, password: self.sshStore.password(for: connection.id), hops: self.sshStore.hops(for: connection))
            self.terminalClients[connection.id] = client
            session.startSSH(client.shellInvocation(directory: nil))
        }
        controller.onClosed = { [weak self] closed in self?.terminalWindows.removeAll { $0 === closed } }
        terminalWindows.append(controller)
        controller.showWindow(nil)
        controller.focus()
    }

    @objc private func sshLocalChosen() {
        openTerminalPane()
        terminalIsPinned = true
        let directory = active.source.isRemote ? FileManager.default.homeDirectoryForCurrentUser.path : active.path
        let session = terminalPane.show(target: .local, title: L10n.t("panel.local"), directory: directory, restart: true) { $0.startLocal() }
        window?.makeFirstResponder(session.view)
    }

    /// Ctrl+Tab: moves the keyboard between the panels and the terminal.
    func switchTerminalFocus() {
        if terminalIsFocused {
            activate(active)
        } else if let view = terminalPane.current?.view, !terminalPane.isHidden {
            window?.makeFirstResponder(view)
        } else {
            showTerminal()
        }
    }

    /// Follows the panel only where it is safe: an idle local shell. A remote one gets its cd on F9,
    /// because nothing here can tell whether it is at a prompt or inside a program.
    private static let lastFoldersKey = "lastFolders.v1"

    /// Remembers each panel's folder for the next start. Folders on a server or inside an archive are not kept.
    private func rememberFolder(of panel: PanelController) {
        guard !panel.source.isRemote, !panel.isInArchive else { return }
        var saved = UserDefaults.standard.dictionary(forKey: Self.lastFoldersKey) as? [String: String] ?? [:]
        saved[panel === left ? "left" : "right"] = panel.path
        UserDefaults.standard.set(saved, forKey: Self.lastFoldersKey)
    }

    private func panelPathChanged(_ panel: PanelController) {
        rememberFolder(of: panel)
        updateFavoriteToggle()
        guard !terminalPane.isHidden, !terminalIsPinned, panel === active, let target = terminalTarget(for: panel) else { return }
        guard let session = terminalPane.runningSession(for: target) else {
            if window?.firstResponder === panel.table { presentTerminal(for: panel) }
            return
        }
        if session.isLocalShellIdle { session.changeDirectory(panel.path) }
    }

    private func clampedTerminalHeight(_ height: CGFloat) -> CGFloat {
        let available = (window?.contentView?.bounds.height ?? 800) - 260
        return min(max(height, Self.minimumTerminalHeight), max(available, Self.minimumTerminalHeight))
    }

    private func resizeTerminal(by delta: CGFloat) {
        terminalHeight.constant = clampedTerminalHeight(terminalHeight.constant - delta)
        UserDefaults.standard.set(Double(terminalHeight.constant), forKey: "terminalHeight")
    }

    @objc func toggleTerminalPane(_ sender: Any?) {
        if terminalPane.isHidden { showTerminal() } else { hideTerminal() }
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.window, self.window?.attachedSheet == nil else { return event }
            let flags = event.modifierFlags.intersection([.command, .control, .option])
            guard event.keyCode == 48, flags == .control else { return event }
            self.switchTerminalFocus()
            return nil
        }
    }

    /// Shift+F9: the separate Terminal app.
    private func openTerminal() {
        let panel = active
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        let configuration = NSWorkspace.OpenConfiguration()
        let finish: (NSRunningApplication?, Error?) -> Void = { [weak self] _, error in
            if let error { DispatchQueue.main.async { self?.showError(error.localizedDescription) } }
        }
        guard let site = panel.site else {
            NSWorkspace.shared.open([URL(fileURLWithPath: panel.path, isDirectory: true)], withApplicationAt: terminal, configuration: configuration, completionHandler: finish)
            return
        }
        guard site.proto == .ssh else {
            showToast(L10n.t("terminal.noShell"))
            return
        }
        guard let client = panel.source as? SSHClient else { return }
        // Terminal runs .command files, which opens the session without any extra permission.
        // The saved password stays out of this file, so ssh asks for it there.
        let arguments = client.shellInvocation(directory: panel.path).arguments
        let script = "#!/bin/sh\nrm -f \"$0\"\nexec /usr/bin/ssh \(arguments.map(SSHClient.shellQuote).joined(separator: " "))\n"
        let file = temporaryRoot.appendingPathComponent("ssh-\(UUID().uuidString).command")
        do {
            try Data(script.utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: configuration, completionHandler: finish)
        } catch {
            showError(error.localizedDescription)
        }
    }

    // MARK: Archives

    func blockedByArchive(_ panel: PanelController) -> Bool {
        guard panel.isInArchive else { return false }
        showToast(L10n.t("archive.readOnly"))
        return true
    }

    /// Enter on an archive lists what is inside. An archive on a server is fetched first.
    private func openArchive(_ entry: FileEntry, kind: ArchiveKind, in panel: PanelController) {
        if panel.source.isRemote { showToast(L10n.t("status.downloading", entry.name)) }
        localCopy(of: entry, in: panel) { [weak self, weak panel] url in
            guard let self, let panel, let url else { return }
            panel.enterArchive(ArchiveSource(file: url, kind: kind), name: entry.name) { [weak self] error in
                guard let self else { return }
                if let error {
                    self.showError(error.localizedDescription, title: L10n.t("archive.cannotOpen", entry.name))
                } else {
                    self.toast.isHidden = true
                }
            }
        }
    }

    /// Option+F5: asks for the format and name, compresses, then sends one archive to the other panel.
    private func startPack() {
        let from = active
        let to = other
        let selection = from.selection
        if selection.isEmpty || blockedByArchive(to) { return }

        let formats = ArchiveFormat.allCases
        let popup = NSPopUpButton()
        popup.autoenablesItems = false
        popup.addItems(withTitles: formats.map(\.title))
        for (index, format) in formats.enumerated() {
            popup.item(at: index)?.isEnabled = format.supports(selection)
        }
        let saved = ArchiveFormat(rawValue: UserDefaults.standard.string(forKey: "pack.format") ?? "") ?? .zip
        popup.selectItem(at: formats.firstIndex(of: saved.supports(selection) ? saved : .zip) ?? 0)

        let base: String
        if selection.count == 1 {
            base = selection[0].name
        } else {
            let folder = from.isInArchive ? "" : PathUtil.lastComponent(from.path)
            base = folder.isEmpty || folder == "/" ? "archive" : folder
        }
        let nameField = NSTextField(frame: .zero)
        let nameFor = { (format: ArchiveFormat) in "\(base).\(format.fileExtension)" }
        nameField.stringValue = nameFor(formats[popup.indexOfSelectedItem])
        let helper = PackDialogHelper { [weak popup, weak nameField] in
            guard let popup, let nameField else { return }
            nameField.stringValue = nameFor(formats[popup.indexOfSelectedItem])
        }
        popup.target = helper
        popup.action = #selector(PackDialogHelper.changed)

        let grid = NSGridView(views: [
            [NSTextField(labelWithString: L10n.t("pack.format")), popup],
            [NSTextField(labelWithString: L10n.t("pack.name")), nameField],
        ])
        grid.column(at: 0).xPlacement = .trailing
        grid.rowSpacing = 8
        grid.frame = NSRect(x: 0, y: 0, width: 420, height: 62)
        nameField.widthAnchor.constraint(equalToConstant: 320).isActive = true

        let alert = NSAlert()
        alert.messageText = L10n.t("pack.title", String(selection.count))
        var names = selection.prefix(5).map(\.name).joined(separator: "\n")
        if selection.count > 5 { names += "\n" + L10n.t("copy.more", String(selection.count - 5)) }
        alert.informativeText = names + "\n\n" + L10n.t("copy.target") + ": " + to.path
        alert.accessoryView = grid
        alert.addButton(withTitle: L10n.t("pack.confirm"))
        addCancel(to: alert)
        alert.window.initialFirstResponder = nameField
        present(alert) { [weak self] button in
            withExtendedLifetime(helper) {}
            guard let self, button == 0 else { return }
            let name = nameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !name.contains("/") else { return }
            let format = formats[popup.indexOfSelectedItem]
            UserDefaults.standard.set(format.rawValue, forKey: "pack.format")
            self.pack(selection: selection, from: from, to: to, format: format, name: name)
        }
    }

    private func pack(selection: [FileEntry], from: PanelController, to: PanelController, format: ArchiveFormat, name: String) {
        guard let window else { return }
        let source = from.source
        let directory = from.path
        let destination = to.source
        let destinationPath = to.path
        let work = temporaryRoot.appendingPathComponent("pack-\(UUID().uuidString)")
        let sheet = BusySheet(message: L10n.t("pack.working", name), cancelTitle: L10n.t("common.cancel"))
        window.beginSheet(sheet.window)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            do {
                let output = try ArchiveCreator.pack(selection: selection, from: source, directory: directory, format: format, name: name, workFolder: work, isCancelled: sheet.isCancelled)
                let size = (try? output.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                let entry = FileEntry(name: name, isDirectory: false, size: Int64(size), date: Date())
                let plan = try TransferPlanner.plan(selection: [entry], from: LocalSource(), sourceDirectory: output.deletingLastPathComponent().path, to: destination, destinationDirectory: destinationPath)
                DispatchQueue.main.async {
                    guard let self else { return }
                    window.endSheet(sheet.window)
                    from.clearMarks()
                    self.packFolders.append(work)
                    self.sendPacked(plan: plan, name: name, from: from, to: to, destination: destination, size: Int64(size))
                }
            } catch {
                try? FileManager.default.removeItem(at: work)
                DispatchQueue.main.async {
                    window.endSheet(sheet.window)
                    if (error as? MCError)?.isCancelled != true { self?.showError(error.localizedDescription) }
                }
            }
        }
    }

    /// A file with the same name is never replaced without asking. Return does nothing in this dialog.
    private func sendPacked(plan: TransferPlan, name: String, from: PanelController, to: PanelController, destination: FileSource, size: Int64) {
        let send = { [weak self] in
            guard let self else { return }
            let parallel = [from.site, to.site].compactMap { $0?.parallel }.min() ?? 4
            let title = L10n.t(destination.isRemote ? "queue.toServer" : "queue.toDisk", "1") + " · " + name + " · " + Format.size(size)
            self.engine.start(plan: plan, title: title, source: LocalSource(), destination: destination, move: false, parallel: parallel)
            self.startQueueTimer()
        }
        guard let conflict = plan.conflicts.first else { return send() }
        let rename = { [weak self] in
            guard let self else { return }
            self.askNewName(for: conflict, in: plan, destination: destination) { [weak self] renamed in
                guard let self else { return }
                if let renamed {
                    self.engine.start(plan: renamed, title: L10n.t(destination.isRemote ? "queue.toServer" : "queue.toDisk", "1") + " · " + name, source: LocalSource(), destination: destination, move: false, parallel: [from.site, to.site].compactMap { $0?.parallel }.min() ?? 4)
                    self.startQueueTimer()
                } else {
                    self.sendPacked(plan: plan, name: name, from: from, to: to, destination: destination, size: size)
                }
            }
        }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.t("conflict.title")
        alert.informativeText = conflict.relative + "\n\n" + L10n.t("conflict.target") + ": " + Format.size(conflict.destination.size) + "  " + Format.date(conflict.destination.date)
        alert.addButton(withTitle: L10n.t("conflict.rename")).keyEquivalent = "r"
        alert.addButton(withTitle: L10n.t("conflict.overwrite")).keyEquivalent = "o"
        addCancel(to: alert)
        present(alert) { [weak self] button in
            if button == 0 { rename() } else if button == 1 { send() } else { self?.removeFinishedPackFolders() }
        }
    }

    private func removeFinishedPackFolders() {
        guard engine.snapshots().allSatisfy(\.isFinished) else { return }
        packFolders.forEach { try? FileManager.default.removeItem(at: $0) }
        packFolders = []
    }

    // MARK: Search

    /// Option+F7 or Cmd+F: searches below the active panel's folder.
    @objc func showSearch(_ sender: Any?) {
        let panel = active
        let source = panel.source
        let title = panel.path
        let search = SearchWindowController(source: source, root: panel.path, rootTitle: title)
        search.onOpen = { [weak self, weak panel] hit in
            guard let self, let panel else { return }
            // The panel may have moved to another server since the search began.
            guard panel.source === source else { return self.showToast(L10n.t("search.panelMoved")) }
            panel.load(path: hit.directory, select: hit.entry.name)
            self.window?.makeKeyAndOrderFront(nil)
            self.activate(panel)
        }
        search.onClose = { [weak self, weak search] in
            self?.searchWindows.removeAll { $0 === search }
        }
        searchWindows.append(search)
        search.showWindow(nil)
    }

    // MARK: Favorites

    private static let favoritesChangedName = Notification.Name("macdows.favoritesChanged")

    @objc private func favoritesChanged() { reloadFavorites() }

    private func favoritesDidChange() {
        NotificationCenter.default.post(name: Self.favoritesChangedName, object: nil)
    }

    private func favoriteLocation(_ favorite: FavoriteFolder, sites: [Site]) -> String {
        guard let id = favorite.siteID else { return (favorite.path as NSString).abbreviatingWithTildeInPath }
        let name = sites.first { $0.id == id }?.name ?? "?"
        return "\(name): \(favorite.path)"
    }

    /// The row at the top. Chips that don't fit drop off the end; F1 always lists everything.
    func reloadFavorites() {
        favoriteChips.forEach { $0.removeFromSuperview() }
        let sites = store.load()
        favoriteChips = favorites.load().enumerated().map { index, favorite in
            let chip = NSButton()
            topButton(chip, #selector(favoriteChipClicked(_:)))
            chip.title = favorite.name
            chip.tag = index
            chip.toolTip = favoriteLocation(favorite, sites: sites)
            topBar.insertArrangedSubview(chip, at: index + 1)
            topBar.setVisibilityPriority(.init(rawValue: NSStackView.VisibilityPriority.detachOnlyIfNecessary.rawValue - Float(index)), for: chip)
            return chip
        }
        updateFavoriteToggle()
    }

    private func updateFavoriteToggle() {
        let isFavorite = !active.isInArchive && favorites.find(path: active.path, siteID: active.site?.id) != nil
        favoriteToggle.title = isFavorite ? "★" : "☆"
        favoriteToggle.toolTip = L10n.t(isFavorite ? "favorites.removeCurrent" : "favorites.addCurrent")
    }

    @objc private func toggleFavoriteClicked() {
        if blockedByArchive(active) { return }
        if let existing = favorites.find(path: active.path, siteID: active.site?.id) {
            favorites.remove(id: existing.id)
        } else {
            favorites.add(path: active.path, siteID: active.site?.id)
        }
        favoritesDidChange()
    }

    @objc private func favoriteChipClicked(_ sender: NSButton) {
        let list = favorites.load()
        guard sender.tag < list.count else { return reloadFavorites() }
        go(to: list[sender.tag], in: active)
    }

    @objc private func favoriteMenuChosen(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let favorite = favorites.load().first(where: { $0.id == id }) else { return }
        go(to: favorite, in: active)
    }

    @objc private func removeFavoriteChosen(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        favorites.remove(id: id)
        favoritesDidChange()
    }

    func favoritesMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let list = favorites.load()
        let sites = store.load()
        let currentID = favorites.find(path: active.path, siteID: active.site?.id)?.id
        for (index, favorite) in list.enumerated() {
            let item = NSMenuItem(title: "\(favorite.name)    \(favoriteLocation(favorite, sites: sites))", action: #selector(favoriteMenuChosen(_:)), keyEquivalent: index < 9 ? String(index + 1) : "")
            item.keyEquivalentModifierMask = []
            item.target = self
            item.representedObject = favorite.id
            item.state = favorite.id == currentID ? .on : .off
            menu.addItem(item)
        }
        if list.isEmpty {
            let empty = NSMenuItem(title: L10n.t("favorites.empty"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        menu.addItem(.separator())
        let toggle = NSMenuItem(title: L10n.t(currentID == nil ? "favorites.addCurrent" : "favorites.removeCurrent"), action: #selector(toggleFavoriteClicked), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        if !list.isEmpty {
            let removal = NSMenu()
            removal.autoenablesItems = false
            for favorite in list {
                let item = NSMenuItem(title: "\(favorite.name)    \(favoriteLocation(favorite, sites: sites))", action: #selector(removeFavoriteChosen(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = favorite.id
                removal.addItem(item)
            }
            let holder = NSMenuItem(title: L10n.t("favorites.remove"), action: nil, keyEquivalent: "")
            holder.submenu = removal
            menu.addItem(holder)
        }
        return menu
    }

    /// F1: the list opens over the active panel, and the favorite goes to that panel.
    private func showFavoritesMenu() {
        guard window?.attachedSheet == nil else { return }
        reloadFavorites()
        let view = active.view
        favoritesMenu().popUp(positioning: nil, at: NSPoint(x: 24, y: view.bounds.height - 40), in: view)
    }

    /// Opens a favorite, changing to local disk or connecting to its server when the panel is elsewhere.
    func go(to favorite: FavoriteFolder, in panel: PanelController) {
        let failed: (Error?) -> Void = { [weak self, weak panel] error in
            guard let self, let panel else { return }
            if let error {
                self.showError(error.localizedDescription)
            } else {
                self.toast.isHidden = true
                self.activate(panel)
            }
        }
        if favorite.siteID == panel.site?.id && !panel.isInArchive {
            panel.load(path: favorite.path, select: nil, completion: failed)
        } else if let id = favorite.siteID {
            guard let site = store.load().first(where: { $0.id == id }) else {
                showToast(L10n.t("favorites.siteGone"))
                return
            }
            showToast(L10n.t("sites.connecting", site.name))
            let source = SourceFactory.make(site: site, password: store.password(for: id))
            panel.connect(site: site, source: source, path: favorite.path, completion: failed)
        } else {
            panel.connect(site: nil, source: LocalSource(), path: favorite.path, completion: failed)
        }
    }

    // MARK: Servers

    private func openSiteManager(for panel: PanelController) {
        guard let window, window.attachedSheet == nil else { return }
        let manager = SiteManagerController(store: store, currentSiteID: panel.site?.id)
        siteManager = manager
        manager.onFinish = { [weak self, weak panel] result in
            guard let self, let panel else { return }
            self.siteManager = nil
            switch result {
            case .cancelled, .saved:
                break
            case .localDisk:
                panel.connect(site: nil, source: LocalSource(), path: FileManager.default.homeDirectoryForCurrentUser.path)
            case .connect(let site, let password):
                self.showToast(L10n.t("sites.connecting", site.name))
                let source = SourceFactory.make(site: site, password: password)
                panel.connect(site: site, source: source, path: site.path) { error in
                    if let error {
                        self.showError(error.localizedDescription, title: L10n.t("sites.connectFailed", site.name))
                    } else {
                        self.toast.isHidden = true
                        self.activate(panel)
                    }
                }
            }
        }
        if let sheet = manager.window { window.beginSheet(sheet) }
    }

    // MARK: Window

    func windowDidBecomeKey(_ notification: Notification) { refreshActive() }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard engine.snapshots().contains(where: { !$0.isFinished }) else { return true }
        let alert = NSAlert()
        alert.messageText = L10n.t("close.title")
        alert.informativeText = L10n.t("close.text")
        addCancel(to: alert)
        let confirm = alert.addButton(withTitle: L10n.t("close.confirm"))
        confirm.keyEquivalent = ""
        present(alert) { [weak self] button in
            guard button == 1, let self else { return }
            self.engine.cancelAll()
            self.window?.close()
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        terminalPane.stopAll()
        terminalWindows.forEach { $0.session.stop() }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        queueTimer?.invalidate()
        editTimer?.invalidate()
        toastTimer?.invalidate()
        viewers.forEach { $0.close() }
        searchWindows.forEach { $0.close() }
        try? FileManager.default.removeItem(at: temporaryRoot)
        onClose?()
    }
}

/// Lets the format popup change the name field while the dialog is open.
private final class PackDialogHelper: NSObject {
    private let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func changed() { action() }
}

/// Small sheet with a spinner, for work that can be cancelled.
private final class BusySheet: NSObject {
    let window: NSWindow
    private let lock = NSLock()
    private var cancelled = false

    init(message: String, cancelTitle: String) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 92), styleMask: [.titled], backing: .buffered, defer: false)
        super.init()
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        let label = NSTextField(labelWithString: message)
        label.lineBreakMode = .byTruncatingMiddle
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [spinner, label])
        let button = NSButton(title: cancelTitle, target: self, action: #selector(cancel))
        button.keyEquivalent = "\u{1b}"
        let stack = NSStackView(views: [row, button])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        window.contentView?.addSubview(stack)
        if let content = window.contentView {
            NSLayoutConstraint.activate([
                stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
                stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
                stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
                row.leadingAnchor.constraint(equalTo: stack.leadingAnchor),
            ])
        }
    }

    @objc private func cancel() {
        lock.lock(); cancelled = true; lock.unlock()
    }

    /// Safe to pass to background work, and keeps the sheet alive until that work ends.
    var isCancelled: () -> Bool {
        { [self] in
            lock.lock(); defer { lock.unlock() }
            return cancelled
        }
    }
}

extension RichEditorController {
    /// Saving refreshes the panel it was opened from.
    fileprivate func configured(by controller: MainWindowController, panel: PanelController) -> RichEditorController {
        onSaved = { [weak panel] in panel?.reload() }
        onMessage = { [weak controller] in controller?.showToast($0) }
        return self
    }
}


// MARK: Side pane (Ctrl+Q, ⌥F3, F12)

extension MainWindowController {
    @objc func previewPaneClicked(_ sender: Any?) { toggleSidePane(.preview) }
    @objc func aiClicked(_ sender: Any?) { toggleSidePane(.ai) }
    @objc func aiSettingsClicked(_ sender: Any?) {
        AISettingsForm.present(on: window) { [weak self] in self?.aiChat?.configChanged() }
    }

    private func toggleSidePane(_ mode: SideMode) {
        if sideMode == mode {
            closeSidePane()
        } else {
            openSidePane(mode)
        }
    }

    private func openSidePane(_ mode: SideMode) {
        let host = other
        if sidePane == nil || sideHost !== host {
            removeSidePaneView()
            let pane = SidePaneView()
            pane.onClose = { [weak self] in self?.closeSidePane() }
            host.view.addSubview(pane)
            NSLayoutConstraint.activate([
                pane.topAnchor.constraint(equalTo: host.view.topAnchor),
                pane.bottomAnchor.constraint(equalTo: host.view.bottomAnchor),
                pane.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
                pane.trailingAnchor.constraint(equalTo: host.view.trailingAnchor),
            ])
            sidePane = pane
            sideHost = host
        }
        sideMode = mode
        guard let pane = sidePane else { return }
        switch mode {
        case .info:
            let content = infoContent ?? InfoPaneContent()
            infoContent = content
            content.finderButton.title = L10n.t("info.finder")
            content.finderButton.target = self
            content.finderButton.action = #selector(infoFinderClicked)
            pane.title = L10n.t("side.info")
            pane.onShare = nil
            pane.setBody(content)
        case .preview:
            let content = previewContent ?? PreviewPaneContent()
            previewContent = content
            pane.title = L10n.t("side.preview")
            pane.onShare = { [weak self] anchor in self?.shareFiles(from: anchor, onlyCursor: true) }
            pane.setBody(content)
        case .ai:
            let chat = aiChat ?? makeAIChat()
            aiChat = chat
            pane.title = L10n.t("side.ai")
            pane.onShare = nil
            pane.detail = chat.summary
            pane.setBody(chat)
            chat.refreshContext()
            window?.makeFirstResponder(chat.input)
            // Nothing to talk to yet: the setup opens by itself, so it never has to be found.
            if !AISettingsStore().load().isReady {
                DispatchQueue.main.async { [weak self, weak chat] in
                    AISettingsForm.present(on: self?.window) { chat?.configChanged() }
                }
            }
        }
        refreshSidePane(immediately: true)
    }

    private func removeSidePaneView() {
        previewContent?.stop()
        sidePane?.removeFromSuperview()
        sidePane = nil
        sideHost = nil
    }

    private func closeSidePane() {
        sideToken += 1
        sideDebounce?.cancel()
        removeSidePaneView()
        sideMode = nil
        activate(active)
    }

    /// The keyboard went to the panel the pane was covering: the pane moves to the other one.
    private func moveSidePane() {
        guard let mode = sideMode else { return }
        sideToken += 1
        removeSidePaneView()
        openSidePane(mode)
    }

    private func refreshSidePane(immediately: Bool = false) {
        guard let mode = sideMode else { return }
        sideDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.updateSidePane() }
        sideDebounce = work
        // Quick on this Mac; on a server every folder size costs round trips, so it waits for the cursor to rest.
        let remote = active.source.isRemote
        let delay: TimeInterval = immediately ? 0 : (mode == .info ? (remote ? 0.8 : 0.15) : (remote ? 0.6 : 0.08))
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func updateSidePane() {
        switch sideMode {
        case .info: updateInfoPane()
        case .preview: updatePreviewPane()
        case .ai: aiChat?.refreshContext()
        case .none: break
        }
    }

    private func makeAIChat() -> AIChatView {
        let chat = AIChatView()
        chat.contextProvider = { [weak self] in
            // The file under the cursor, when it is text on this Mac: nothing goes to a service unless the box is ticked.
            guard let self, let entry = self.active.cursorEntry, !entry.isDirectory, entry.name != "..", !self.active.source.isRemote, entry.size < 5 << 20,
                  let text = TextViewerController.readText(URL(fileURLWithPath: PathUtil.join(self.active.path, entry.name))) else { return nil }
            return (entry.name, text)
        }
        chat.onSettings = { [weak self, weak chat] in
            AISettingsForm.present(on: self?.window) { chat?.configChanged() }
        }
        chat.onEscape = { [weak self] in self?.closeSidePane() }
        chat.onConfigChange = { [weak self] summary in self?.sidePane?.detail = summary }
        return chat
    }

    // MARK: Info

    @objc private func infoFinderClicked() {
        if let path = infoFinderPath { openFinderInfo(path) }
    }

    private func updateInfoPane() {
        guard let content = infoContent, let pane = sidePane else { return }
        let panel = active
        sideToken += 1
        let token = sideToken
        guard let cursor = panel.cursorEntry else {
            content.show(title: "", lines: [])
            return
        }
        let source = panel.source
        var entries = panel.selection
        var title = entries.count == 1 ? entries[0].name : L10n.t("info.items", String(entries.count))
        var whole = false
        if entries.isEmpty, cursor.name == ".." {
            // On ".." the answer is about the folder you are in.
            whole = true
            title = PathUtil.lastComponent(panel.path)
            entries = panel.rows.filter { $0.name != ".." }
        }
        let directory = panel.path
        let location = whole ? PathUtil.parent(panel.path) : panel.path
        let single = !whole && entries.count == 1 ? entries[0] : nil
        pane.detail = location
        infoFinderPath = nil
        if !source.isRemote, whole || entries.count == 1 {
            infoFinderPath = whole ? panel.path : PathUtil.join(panel.path, entries[0].name)
        }
        content.finderButton.isHidden = infoFinderPath == nil

        let lines = { (totals: SizeTotals?) -> [(String, String)] in
            let wait = L10n.t("info.calculating")
            var rows = [(L10n.t("info.location"), location)]
            if let totals {
                rows.append((L10n.t("info.size"), Format.size(totals.bytes) + " (" + Format.exact(totals.bytes) + " " + L10n.t("info.bytes") + ")"))
                rows.append((L10n.t("info.onDisk"), source.isRemote ? L10n.t("info.notAvailable") : Format.size(totals.bytesOnDisk)))
                rows.append((L10n.t("info.contains"), L10n.t("info.containsValue", String(totals.files), String(totals.folders - (single?.isDirectory == true ? 1 : 0)))))
            } else {
                rows += [(L10n.t("info.size"), wait), (L10n.t("info.onDisk"), wait), (L10n.t("info.contains"), wait)]
            }
            if let single {
                rows.append((L10n.t("info.modified"), Format.date(single.date)))
                rows.append((L10n.t("info.permissions"), single.permissions ?? "—"))
                rows.append((L10n.t("info.owner"), single.owner ?? "—"))
            }
            return rows
        }
        content.show(title: title, lines: lines(nil))

        // Moving on cancels the count that is still running, so arrowing through folders never piles work up.
        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak panel] in
            let cancelled: () -> Bool = { [weak self] in self?.sideToken != token }
            do {
                let totals = try SizeCalculator.total(of: entries, in: directory, source: source, isCancelled: cancelled)
                DispatchQueue.main.async {
                    guard let self, self.sideToken == token else { return }
                    self.infoContent?.show(title: title, lines: lines(totals))
                    if let only = single, only.isDirectory { panel?.setComputedSize(totals.bytes, for: only.name) }
                }
                // Marked folders each get their own figure in the list.
                if single == nil && !whole {
                    for entry in entries where entry.isDirectory {
                        let inner = try SizeCalculator.total(of: [entry], in: directory, source: source, isCancelled: cancelled)
                        DispatchQueue.main.async { if self?.sideToken == token { panel?.setComputedSize(inner.bytes, for: entry.name) } }
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self, self.sideToken == token, !((error as? MCError)?.isCancelled ?? false) else { return }
                    self.infoContent?.show(title: title, lines: [(L10n.t("info.location"), location), ("", error.localizedDescription)])
                }
            }
        }
    }

    // MARK: Preview

    private static let previewTextLimit = 200_000
    private static let previewRemoteLimit: Int64 = 8 << 20

    private func updatePreviewPane() {
        guard let content = previewContent, let pane = sidePane else { return }
        let panel = active
        sideToken += 1
        let token = sideToken
        guard let entry = panel.cursorEntry else {
            content.show(message: "")
            return
        }
        pane.detail = entry.name == ".." ? panel.path : entry.name
        if entry.name == ".." {
            content.show(message: panel.path)
            return
        }
        if entry.isDirectory {
            let source = panel.source
            let path = PathUtil.join(panel.path, entry.name)
            content.show(message: L10n.t("info.calculating"))
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let names = ((try? source.list(path)) ?? []).sorted { ($0.isDirectory ? 0 : 1, $0.name.lowercased()) < ($1.isDirectory ? 0 : 1, $1.name.lowercased()) }
                let text = names.prefix(300).map { ($0.isDirectory ? "▸ " : "   ") + $0.name }.joined(separator: "\n")
                DispatchQueue.main.async {
                    guard let self, self.sideToken == token else { return }
                    let more = names.count > 300 ? "\n…" : ""
                    self.previewContent?.show(text: names.isEmpty ? L10n.t("preview.emptyFolder") : text + more, monospaced: false)
                }
            }
            return
        }
        if panel.source.isRemote, entry.size > Self.previewRemoteLimit {
            content.show(message: L10n.t("preview.tooBig", Format.size(entry.size)))
            return
        }
        if panel.source.isRemote { content.show(message: L10n.t("status.downloading", entry.name)) }
        localCopy(of: entry, in: panel) { [weak self] url in
            guard let self, self.sideToken == token, let content = self.previewContent else { return }
            guard let url else { return content.show(message: L10n.t("preview.none", entry.name)) }
            if (entry.name as NSString).pathExtension.lowercased() == "pdf" {
                // All the pages, as F3 shows them, not only the first.
                content.show(document: url)
            } else if self.isImage(entry.name) {
                DispatchQueue.global(qos: .userInitiated).async {
                    let decoded = ImageDecoder.decode(url, maxPixels: 1800)
                    DispatchQueue.main.async {
                        guard self.sideToken == token else { return }
                        if let decoded { self.previewContent?.show(image: decoded.image) } else { self.previewContent?.show(message: L10n.t("preview.none", entry.name)) }
                    }
                }
            } else if DocumentPreviewController.isDocument(entry.name) {
                content.show(document: url)
            } else if MediaViewerController.isMedia(entry.name) {
                content.show(media: url)
            } else {
                DispatchQueue.global(qos: .userInitiated).async {
                    let text = TextViewerController.readText(url)
                    DispatchQueue.main.async {
                        guard self.sideToken == token else { return }
                        if let text, let html = TextViewerController.pageHTML(fileName: entry.name, text: text) {
                            let page = TextViewerController.PageView(html: html, folder: panel.path, source: panel.source.isRemote ? panel.source : nil, queue: self.downloadQueue)
                            self.previewContent?.show(page: page, source: String(text.prefix(Self.previewTextLimit)))
                        } else if let text { self.previewContent?.show(text: String(text.prefix(Self.previewTextLimit))) } else { self.previewContent?.show(message: L10n.t("preview.none", entry.name)) }
                    }
                }
            }
        }
    }
}

// MARK: F4 on Word and Excel files

extension MainWindowController {
    /// An .xlsx file in the small sheet editor. Only for files on this Mac.
    fileprivate func openSheet(_ entry: FileEntry, in panel: PanelController) {
        guard !panel.source.isRemote else { return launchWithAssociatedApp(entry, in: panel) }
        let url = URL(fileURLWithPath: PathUtil.join(panel.path, entry.name))
        if let open = viewers.compactMap({ $0 as? SheetEditorController }).first(where: { $0.window?.title == entry.name }) {
            open.showWindow(nil)
            return
        }
        guard let sheet = try? SheetFile.read(url) else { return showError(L10n.t("sheet.openFailed", entry.name)) }
        let editor = SheetEditorController(url: url, sheet: sheet, title: entry.name)
        editor.onSaved = { [weak panel] in panel?.reload() }
        editor.onMessage = { [weak self] in self?.showToast($0) }
        viewers.append(editor)
        editor.onClosed = { [weak self, weak editor] in self?.viewers.removeAll { $0 === editor } }
        editor.showWindow(nil)
    }

    /// A Word file (or .doc, .rtf, .odt) opens in the Write editor as a new document, to be saved as .docx or HTML.
    fileprivate func openWordFile(_ entry: FileEntry, in panel: PanelController) {
        if panel.source.isRemote { showToast(L10n.t("status.downloading", entry.name)) }
        localCopy(of: entry, in: panel, reuse: false) { [weak self, weak panel] url in
            guard let self, let panel, let url else { return }
            guard let html = DocumentImport.html(from: url) else { return self.showError(L10n.t("word.openFailed", entry.name)) }
            let source = panel.source.isRemote ? panel.source : nil
            let editor = RichEditorController(target: nil, file: EditorDocument(text: html, encoding: .utf8, usesCRLF: false), stamp: nil, folder: panel.path, source: source, queue: self.downloadQueue)
            editor.suggestedName = ((entry.name as NSString).deletingPathExtension as String) + ".docx"
            editor.markImported()
            editor.configured(by: self, panel: panel).showWindow(nil)
        }
    }
}
