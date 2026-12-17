import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private var windows: [MainWindowController] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        Theme.activate()
        buildMenu()
        NotificationCenter.default.addObserver(forName: .languageChanged, object: nil, queue: .main) { [weak self] _ in
            self?.buildMenu()
        }
        newWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard OpenDocuments.hasUnsavedWork else { return .terminateNow }
        OpenDocuments.confirmQuit { NSApp.reply(toApplicationShouldTerminate: $0) }
        return .terminateLater
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    /// Every window is independent: its own panels, connections and transfer queue.
    @objc func newWindow(_ sender: Any?) {
        let controller = MainWindowController()
        controller.onClose = { [weak self, weak controller] in
            self?.windows.removeAll { $0 === controller }
        }
        windows.append(controller)
        controller.showWindow(nil)
    }

    @objc private func showHelp(_ sender: Any?) { HelpWindowController.show() }
    @objc private func openGitHub(_ sender: Any?) { NSWorkspace.shared.open(AppVersion.repository) }
    /// The notices the open source parts ask to go with every copy.
    @objc private func showLicenses(_ sender: Any?) {
        guard let url = Bundle.main.url(forResource: "ThirdPartyLicenses", withExtension: "txt") else { return }
        NSWorkspace.shared.open(url)
    }
    @objc private func openReleases(_ sender: Any?) { NSWorkspace.shared.open(AppVersion.releases) }

    /// The standard panel, with the GitHub page as a link under the version.
    @objc private func showAbout(_ sender: Any?) {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let link = AppVersion.repository.absoluteString.replacingOccurrences(of: "https://", with: "")
        let credits = NSAttributedString(string: link, attributes: [
            .link: AppVersion.repository,
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .paragraphStyle: style,
        ])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
        NSApp.activate(ignoringOtherApps: true)
    }
    @objc private func biggerText(_ sender: Any?) { AppFont.size += 1 }
    @objc private func smallerText(_ sender: Any?) { AppFont.size -= 1 }
    @objc private func defaultText(_ sender: Any?) { AppFont.size = AppFont.defaultSize }
    @objc private func chooseFont(_ sender: NSMenuItem) {
        if let family = sender.representedObject as? String { AppFont.family = family }
    }

    @objc private func chooseTheme(_ sender: NSMenuItem) {
        if let name = sender.representedObject as? String, let choice = Theme.Choice(rawValue: name) { Theme.choice = choice }
    }

    @objc private func chooseLanguage(_ sender: NSMenuItem) {
        if let code = sender.representedObject as? String { L10n.language = code }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(chooseLanguage(_:)) {
            menuItem.state = (menuItem.representedObject as? String) == L10n.language ? .on : .off
        }
        if menuItem.action == #selector(chooseTheme(_:)) {
            menuItem.state = (menuItem.representedObject as? String) == Theme.choice.rawValue ? .on : .off
        }
        if menuItem.action == #selector(chooseFont(_:)) {
            menuItem.state = (menuItem.representedObject as? String) == AppFont.family ? .on : .off
        }
        return true
    }

    private func item(_ title: String, _ action: Selector?, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = target
        return item
    }

    private func buildMenu() {
        let t = L10n.t
        let main = NSMenu()

        let appMenu = NSMenu()
        appMenu.addItem(item(t("menu.about", []), #selector(showAbout(_:)), target: self))
        appMenu.addItem(.separator())
        appMenu.addItem(item(t("menu.hide", []), #selector(NSApplication.hide(_:)), "h"))
        appMenu.addItem(item(t("menu.quit", []), #selector(NSApplication.terminate(_:)), "q"))

        let fileMenu = NSMenu(title: t("menu.file", []))
        fileMenu.addItem(item(t("menu.newWindow", []), #selector(newWindow(_:)), "n", target: self))
        fileMenu.addItem(item(t("menu.newFile", []), #selector(MainWindowController.newFileClicked(_:)), String(UnicodeScalar(NSF7FunctionKey)!), .shift))
        fileMenu.addItem(item(t("menu.finder", []), #selector(MainWindowController.finderClicked(_:)), String(UnicodeScalar(NSF12FunctionKey)!), .shift))
        fileMenu.addItem(item(t("menu.ai", []), #selector(MainWindowController.aiClicked(_:)), String(UnicodeScalar(NSF12FunctionKey)!), []))
        fileMenu.addItem(item(t("menu.aiSettings", []), #selector(MainWindowController.aiSettingsClicked(_:))))
        fileMenu.addItem(item(t("menu.previewPane", []), #selector(MainWindowController.previewPaneClicked(_:)), String(UnicodeScalar(NSF3FunctionKey)!), .option))
        fileMenu.addItem(item(t("menu.compare", []), #selector(MainWindowController.compareClicked(_:)), String(UnicodeScalar(NSF2FunctionKey)!), .option))
        fileMenu.addItem(item(t("menu.mirror", []), #selector(MainWindowController.mirrorClicked(_:)), String(UnicodeScalar(NSF2FunctionKey)!), []))
        fileMenu.addItem(item(t("menu.sites", []), #selector(MainWindowController.showSiteManager(_:)), "k"))
        fileMenu.addItem(item(t("menu.sshConnections", []), #selector(MainWindowController.manageSSHClicked(_:)), "k", [.command, .shift]))
        fileMenu.addItem(item(t("menu.search", []), #selector(MainWindowController.showSearch(_:)), "f"))
        fileMenu.addItem(item(t("menu.share", []), #selector(MainWindowController.shareClicked(_:)), String(UnicodeScalar(NSF11FunctionKey)!), []))
        fileMenu.addItem(.separator())
        fileMenu.addItem(item(t("menu.multiRename", []), #selector(MainWindowController.multiRenameClicked(_:)), "m", .control))
        fileMenu.addItem(item(t("menu.attributes2", []), #selector(MainWindowController.attributesClicked(_:))))
        fileMenu.addItem(item(t("menu.split", []), #selector(MainWindowController.splitClicked(_:))))
        fileMenu.addItem(item(t("menu.join", []), #selector(MainWindowController.joinClicked(_:))))
        fileMenu.addItem(item(t("menu.mergePDF", []), #selector(MainWindowController.mergePDFClicked(_:))))
        fileMenu.addItem(item(t("menu.sync", []), #selector(MainWindowController.syncClicked(_:)), "s", [.control, .shift]))
        fileMenu.addItem(.separator())
        fileMenu.addItem(item(t("menu.print", []), Selector(("printCurrent:")), "p"))
        fileMenu.addItem(item(t("menu.close", []), #selector(NSWindow.performClose(_:)), "w"))

        // Text fields in the site manager need these for copy and paste.
        let editMenu = NSMenu(title: t("menu.edit", []))
        editMenu.addItem(item(t("menu.undo", []), Selector(("undo:")), "z"))
        editMenu.addItem(item(t("menu.redo", []), Selector(("redo:")), "z", [.command, .shift]))
        editMenu.addItem(.separator())
        editMenu.addItem(item(t("menu.cut", []), #selector(NSText.cut(_:)), "x"))
        editMenu.addItem(item(t("menu.copy", []), #selector(NSText.copy(_:)), "c"))
        editMenu.addItem(item(t("menu.paste", []), #selector(NSText.paste(_:)), "v"))
        editMenu.addItem(item(t("menu.selectAll", []), #selector(NSText.selectAll(_:)), "a"))

        let viewMenu = NSMenu(title: t("menu.view", []))
        viewMenu.addItem(item(t("menu.sortName", []), #selector(MainWindowController.sortByName(_:)), "1"))
        viewMenu.addItem(item(t("menu.sortSize", []), #selector(MainWindowController.sortBySize(_:)), "2"))
        viewMenu.addItem(item(t("menu.sortDate", []), #selector(MainWindowController.sortByDate(_:)), "3"))
        viewMenu.addItem(item(t("menu.sortRecent", []), #selector(MainWindowController.sortByRecent(_:)), "4"))
        viewMenu.addItem(item(t("menu.sortExt", []), #selector(MainWindowController.sortByExtension(_:)), "5"))
        viewMenu.addItem(item(t("menu.pathBox", []), #selector(MainWindowController.focusPathField(_:)), "l"))
        viewMenu.addItem(.separator())
        viewMenu.addItem(item(t("menu.hidden", []), #selector(MainWindowController.toggleHiddenFiles(_:)), ".", [.command, .shift]))
        viewMenu.addItem(item(t("menu.attributes", []), #selector(MainWindowController.toggleAttributes(_:)), "a", [.command, .shift]))
        viewMenu.addItem(item(t("menu.refresh", []), #selector(MainWindowController.refreshPanels(_:)), "r"))
        viewMenu.addItem(item(t("menu.terminalPane", []), #selector(MainWindowController.toggleTerminalPane(_:)), "j"))

        viewMenu.addItem(item(t("menu.ftpList", []), #selector(MainWindowController.showFTPMenu(_:)), String(UnicodeScalar(NSF9FunctionKey)!), .option))
        viewMenu.addItem(item(t("menu.sshList", []), #selector(MainWindowController.showTerminalMenu(_:)), String(UnicodeScalar(NSF10FunctionKey)!), .option))
        viewMenu.addItem(.separator())
        viewMenu.addItem(item(t("menu.textBigger", []), #selector(biggerText(_:)), "+", target: self))
        // Layouts where + needs Shift send = with Command.
        let biggerAlternate = item(t("menu.textBigger", []), #selector(biggerText(_:)), "=", target: self)
        biggerAlternate.isHidden = true
        biggerAlternate.allowsKeyEquivalentWhenHidden = true
        viewMenu.addItem(biggerAlternate)
        viewMenu.addItem(item(t("menu.textSmaller", []), #selector(smallerText(_:)), "-", target: self))
        viewMenu.addItem(item(t("menu.textDefault", []), #selector(defaultText(_:)), "0", target: self))
        let fontMenu = NSMenu(title: t("menu.font", []))
        for family in AppFont.families {
            let title = family == AppFont.systemFamily ? t("menu.fontSystem", []) : family
            let entry = item(title, #selector(chooseFont(_:)), target: self)
            entry.representedObject = family
            fontMenu.addItem(entry)
        }
        let fontHolder = NSMenuItem(title: t("menu.font", []), action: nil, keyEquivalent: "")
        fontHolder.submenu = fontMenu
        viewMenu.addItem(fontHolder)
        let themeMenu = NSMenu(title: t("menu.theme", []))
        for choice in Theme.Choice.allCases {
            let entry = item(t(choice.titleKey, []), #selector(chooseTheme(_:)), target: self)
            entry.representedObject = choice.rawValue
            themeMenu.addItem(entry)
        }
        let themeHolder = NSMenuItem(title: t("menu.theme", []), action: nil, keyEquivalent: "")
        themeHolder.submenu = themeMenu
        viewMenu.addItem(themeHolder)

        let languageMenu = NSMenu(title: t("menu.language", []))
        for language in L10n.available {
            let entry = item(language.name, #selector(chooseLanguage(_:)), target: self)
            entry.representedObject = language.code
            languageMenu.addItem(entry)
        }

        let markMenu = NSMenu(title: t("menu.mark", []))
        markMenu.addItem(item(t("menu.markGroup", []), #selector(MainWindowController.markGroupClicked(_:)), "=", .control))
        markMenu.addItem(item(t("menu.unmarkGroup", []), #selector(MainWindowController.unmarkGroupClicked(_:)), "-", .control))
        markMenu.addItem(item(t("menu.invertMarks", []), #selector(MainWindowController.invertMarksClicked(_:)), "i", .control))
        markMenu.addItem(item(t("menu.markSameExt", []), #selector(MainWindowController.markSameExtensionClicked(_:))))
        markMenu.addItem(.separator())
        markMenu.addItem(item(t("menu.copyNames", []), #selector(MainWindowController.copyNamesClicked(_:)), "c", .control))
        markMenu.addItem(item(t("menu.copyPaths", []), #selector(MainWindowController.copyPathsClicked(_:)), "c", [.control, .shift]))
        markMenu.addItem(.separator())
        markMenu.addItem(item(t("menu.newTab", []), #selector(MainWindowController.newTabClicked(_:)), "t", .control))
        markMenu.addItem(item(t("menu.closeTab", []), #selector(MainWindowController.closeTabClicked(_:)), "w", .control))
        markMenu.addItem(item(t("menu.nextTab", []), #selector(MainWindowController.nextTabClicked(_:)), "\t", .control))
        markMenu.addItem(item(t("menu.previousTab", []), #selector(MainWindowController.previousTabClicked(_:))))

        let helpMenu = NSMenu(title: t("menu.help", []))
        let f1 = String(UnicodeScalar(NSF1FunctionKey)!)
        helpMenu.addItem(item(t("menu.helpItem", []), #selector(showHelp(_:)), f1, .option, target: self))
        // Option with a brightness key opens Displays unless Fn is held, so this one always works.
        let helpAlternate = item(t("menu.helpItem", []), #selector(showHelp(_:)), "?", target: self)
        helpAlternate.isHidden = true
        helpAlternate.allowsKeyEquivalentWhenHidden = true
        helpMenu.addItem(helpAlternate)
        helpMenu.addItem(.separator())
        helpMenu.addItem(item(t("menu.github", []), #selector(openGitHub(_:)), target: self))
        helpMenu.addItem(item(t("menu.licenses", []), #selector(showLicenses(_:)), target: self))
        helpMenu.addItem(item(t("menu.latest", []), #selector(openReleases(_:)), target: self))

        for submenu in [appMenu, fileMenu, editMenu, markMenu, viewMenu, languageMenu, helpMenu] {
            let holder = NSMenuItem()
            holder.submenu = submenu
            main.addItem(holder)
        }
        NSApp.mainMenu = main
        NSApp.helpMenu = helpMenu
    }
}
