import AppKit
import MacdowsCore

/// Where the AI is set up: which service, its address, model and key. Used by the F12 chat and by Write.
final class AISettingsForm: NSObject {
    private let store: AISettingsStore
    private let provider = NSPopUpButton()
    private let note = NSTextField(wrappingLabelWithString: "")
    private let keyLink = NSButton()
    private let address = NSTextField()
    private let model = NSComboBox()
    private let key = NSSecureTextField()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let loadButton = NSButton(title: "", target: nil, action: nil)
    private let testButton = NSButton(title: "", target: nil, action: nil)
    private let findButton = NSButton(title: "", target: nil, action: nil)
    private var work: Task<Void, Never>?
    let view = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: 270))

    init(store: AISettingsStore = AISettingsStore()) {
        self.store = store
        super.init()
        let saved = store.load()
        provider.addItems(withTitles: AIProviders.all.map(\.name))
        provider.selectItem(at: AIProviders.all.firstIndex { $0.id == saved.providerID } ?? 0)
        provider.target = self
        provider.action = #selector(providerChanged)
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        note.textColor = .secondaryLabelColor
        keyLink.title = L10n.t("ai.getKey")
        keyLink.isBordered = false
        keyLink.contentTintColor = .linkColor
        keyLink.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        keyLink.target = self
        keyLink.action = #selector(openKeyPage)
        model.completes = true
        model.usesDataSource = false
        loadButton.title = L10n.t("ai.loadModels")
        loadButton.target = self
        loadButton.action = #selector(loadModelsClicked)
        testButton.title = L10n.t("ai.test")
        testButton.target = self
        testButton.action = #selector(runTest)
        findButton.title = L10n.t("ai.findWorking")
        findButton.target = self
        findButton.action = #selector(findWorking)
        for button in [loadButton, testButton, findButton] { button.bezelStyle = .rounded; button.controlSize = .small }
        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.maximumNumberOfLines = 3

        func label(_ key: String) -> NSTextField {
            let field = NSTextField(labelWithString: L10n.t(key))
            field.alignment = .right
            field.widthAnchor.constraint(equalToConstant: 70).isActive = true
            return field
        }
        func row(_ views: [NSView]) -> NSStackView {
            let stack = NSStackView(views: views)
            stack.spacing = 8
            stack.alignment = .centerY
            return stack
        }
        address.widthAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
        key.widthAnchor.constraint(greaterThanOrEqualToConstant: 300).isActive = true
        model.widthAnchor.constraint(greaterThanOrEqualToConstant: 250).isActive = true
        let noteRow = row([NSView(), note])
        let stack = NSStackView(views: [
            row([label("ai.provider"), provider]),
            noteRow,
            row([NSView(), keyLink]),
            row([label("ai.address"), address]),
            row([label("ai.model"), model, loadButton]),
            row([NSView(), findButton]),
            row([label("ai.key"), key]),
            row([NSView(), testButton, status]),
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.topAnchor),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor),
            note.widthAnchor.constraint(lessThanOrEqualToConstant: 380),
            status.widthAnchor.constraint(lessThanOrEqualToConstant: 300),
        ])
        fill(with: saved)
    }

    private var chosen: AIProvider { AIProviders.all[max(0, provider.indexOfSelectedItem)] }

    private func fill(with config: AIConfig) {
        let selected = chosen
        note.stringValue = selected.note
        keyLink.isHidden = selected.keyPage == nil
        address.stringValue = config.baseURL
        address.isEnabled = selected.id == "custom"
        model.removeAllItems()
        model.addItems(withObjectValues: AIProviders.choices(for: config, fetched: store.fetchedModels(for: selected.id), working: store.workingModels(for: selected.id), own: store.ownModels(for: selected.id)))
        model.stringValue = config.model
        key.stringValue = config.apiKey
        key.placeholderString = selected.needsKey ? L10n.t("ai.keyNeeded") : L10n.t("ai.keyOptional")
        status.stringValue = ""
        // The service's own list is the one that is right, so it is asked for without being told to.
        if !selected.needsKey || !config.apiKey.isEmpty { loadModels(silent: true) }
    }

    var config: AIConfig {
        AIConfig(providerID: chosen.id,
                 baseURL: address.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
                 model: model.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
                 apiKey: key.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @objc private func providerChanged() { fill(with: store.config(for: chosen.id)) }

    @objc private func openKeyPage() {
        if let page = chosen.keyPage, let url = URL(string: page) { NSWorkspace.shared.open(url) }
    }

    private func show(_ text: String, isError: Bool = false) {
        status.stringValue = text
        status.textColor = isError ? .systemRed : .secondaryLabelColor
    }

    @objc private func loadModelsClicked() { loadModels(silent: false) }

    private func loadModels(silent: Bool) {
        let current = config
        if !silent { show(L10n.t("ai.testing")) }
        work?.cancel()
        work = Task { @MainActor [weak self] in
            do {
                let names = try await AIClient(config: current).models()
                guard let self, self.chosen.id == current.providerID else { return }
                self.store.setFetchedModels(names, for: current.providerID)
                let typed = self.model.stringValue
                self.model.removeAllItems()
                self.model.addItems(withObjectValues: AIProviders.choices(for: current, fetched: names, working: self.store.workingModels(for: current.providerID), own: self.store.ownModels(for: current.providerID)))
                self.model.stringValue = typed.isEmpty ? (names.first ?? "") : typed
                self.show(L10n.t("ai.modelsLoaded", String(names.count)))
            } catch {
                if !silent, !(error is CancellationError) { self?.show(error.localizedDescription, isError: true) }
            }
        }
    }

    /// Tries each model with a tiny request and keeps those that answer: quota and retired names are found here, not in the middle of a chat.
    @objc private func findWorking() {
        let current = config
        guard current.isReady else {
            show(L10n.t(current.model.isEmpty && !current.provider.needsKey ? "ai.needModel" : "ai.needKey"), isError: true)
            return
        }
        show(L10n.t("ai.testing"))
        findButton.isEnabled = false
        work?.cancel()
        work = Task { @MainActor [weak self] in
            // The service's own list is the best list of candidates; its suggestions stand in when that cannot be fetched.
            var candidates = (try? await AIClient(config: current).models()) ?? []
            if candidates.isEmpty { candidates = AIClient.chatModels(current.provider.suggestedModels, provider: current.providerID) }
            if candidates.isEmpty, !current.model.isEmpty { candidates = [current.model] }
            let found = Array(await AIClient.working(among: AIProviders.top(candidates, count: 8), config: current) { done, total in
                DispatchQueue.main.async { self?.show(L10n.t("ai.checking", String(done), String(total))) }
            }.prefix(AIProviders.maxChoices))
            guard let self, !Task.isCancelled, self.chosen.id == current.providerID else { return }
            self.findButton.isEnabled = true
            self.store.setFetchedModels(candidates, for: current.providerID)
            self.store.setWorkingModels(found, for: current.providerID)
            let typed = self.model.stringValue
            self.model.removeAllItems()
            self.model.addItems(withObjectValues: AIProviders.choices(for: current, fetched: candidates, working: found))
            // A model the user named is kept if it answers, even when it was not among those tried; otherwise a working one replaces it.
            var keep = found.contains(typed) || found.isEmpty
            if !keep, !typed.isEmpty {
                var copy = current
                copy.model = typed
                keep = await AIClient(config: copy).answers()
            }
            self.model.stringValue = keep ? typed : found[0]
            self.show(found.isEmpty ? L10n.t("ai.noneWork") : L10n.t("ai.someWork", String(found.count), String(candidates.count)), isError: found.isEmpty)
        }
    }

    @objc private func runTest() {
        let current = config
        guard current.isReady else {
            show(L10n.t(current.model.isEmpty ? "ai.needModel" : "ai.needKey"), isError: true)
            return
        }
        show(L10n.t("ai.testing"))
        work?.cancel()
        work = Task { @MainActor [weak self] in
            do {
                let reply = try await AIClient(config: current).complete([AIMessage(.user, "Reply with the single word: OK")])
                self?.show(L10n.t("ai.testOK", String(reply.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))))
            } catch {
                if !(error is CancellationError) { self?.show(error.localizedDescription, isError: true) }
            }
        }
    }

    func save() {
        work?.cancel()
        let chosenConfig = config
        // A name that is not one of the app's suggestions was the user's own choice, so the menu keeps it.
        if !chosenConfig.provider.suggestedModels.contains(chosenConfig.model) { store.addOwnModel(chosenConfig.model, for: chosenConfig.providerID) }
        store.save(chosenConfig)
    }

    func cancel() { work?.cancel() }

    /// Shows the form as a sheet on `window`. `done` runs after Save.
    static func present(on window: NSWindow?, done: (() -> Void)? = nil) {
        let form = AISettingsForm()
        let alert = NSAlert()
        alert.messageText = L10n.t("ai.settings")
        alert.accessoryView = form.view
        alert.addButton(withTitle: L10n.t("ai.save"))
        alert.addButton(withTitle: L10n.t("common.cancel"))
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            if response == .alertFirstButtonReturn {
                form.save()
                done?()
            } else {
                form.cancel()
            }
        }
        if let window {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }
}

/// Chat and Write ask through here, so a model that went away is replaced the same way in both.
enum AIFallback {
    /// `switched` runs on the main thread with a sentence saying what was changed.
    static func stream(_ messages: [AIMessage], config: AIConfig, store: AISettingsStore = AISettingsStore(),
                       switched: @escaping @MainActor (_ note: String, _ model: String) -> Void) -> AsyncThrowingStream<String, Error> {
        let others = AIProviders.fallbacks(for: config, working: store.workingModels(for: config.providerID), fetched: store.fetchedModels(for: config.providerID))
        let provider = config.providerID
        let box = Unchecked(store)
        return AIClient.resilientStream(messages, config: config, fallbacks: others) { failed, reason, next in
            DispatchQueue.main.async {
                // A model that is gone is dropped for good; one that is only out of quota stays in the menu.
                if reason == .modelGone { box.value.forget(model: failed, for: provider) }
                box.value.setModel(next, for: provider)
                MainActor.assumeIsolated { switched(L10n.t(reason == .modelGone ? "ai.switchedGone" : "ai.switchedLimit", failed, next), next) }
            }
        }
    }

    private struct Unchecked<Value>: @unchecked Sendable {
        let value: Value
        init(_ value: Value) { self.value = value }
    }
}

/// The F12 pane: a conversation with the chosen AI. The text of the file under the cursor can be added to a question.
final class AIChatView: NSView {
    /// The name and text of the file the question can include, or nil when there is none to offer.
    var contextProvider: (() -> (name: String, text: String)?)?
    var onSettings: (() -> Void)?
    var onEscape: (() -> Void)?
    var onConfigChange: ((String) -> Void)?

    let transcript = ChatTranscriptView()
    let input = ChatInputView()
    private let inputScroll = NSScrollView()
    private lazy var inputHeight = inputScroll.heightAnchor.constraint(equalToConstant: 30)
    private let sendButton = NSButton()
    private let settingsButton = NSButton()
    private let newChatButton = NSButton()
    private let contextCheck = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let modelPopup = NSPopUpButton()
    private let store = AISettingsStore()
    nonisolated(unsafe) private static var listedThisRun = Set<String>()
    private var history: [AIMessage] = []
    private var answering: Task<Void, Never>?
    private var currentContext: (name: String, text: String)?

    static let contextLimit = 20_000

    static let systemPrompt = "You are an assistant inside Macdows Commander, a two-panel file manager for macOS. Be concise and practical. Reply in the language the user writes in. When the content of a file is given, base your answer on it."

    init() {
        super.init(frame: .zero)
        input.placeholder = L10n.t("ai.placeholder")
        input.font = AppFont.interface(AppFont.size)
        input.onSend = { [weak self] in self?.sendClicked() }
        input.onEscape = { [weak self] in self?.onEscape?() }
        input.onChange = { [weak self] in self?.fitInput() }
        inputScroll.documentView = input
        inputScroll.hasVerticalScroller = true
        inputScroll.autohidesScrollers = true
        inputScroll.borderType = .noBorder
        inputScroll.wantsLayer = true
        inputScroll.layer?.cornerRadius = 6
        inputScroll.layer?.borderWidth = 1
        inputScroll.layer?.borderColor = NSColor.separatorColor.cgColor
        inputScroll.setContentHuggingPriority(.defaultLow, for: .horizontal)
        sendButton.title = L10n.t("ai.send")
        sendButton.bezelStyle = .rounded
        sendButton.target = self
        sendButton.action = #selector(sendClicked)
        settingsButton.title = "⚙ " + L10n.t("ai.settingsShort")
        settingsButton.toolTip = L10n.t("ai.settings")
        settingsButton.bezelStyle = .rounded
        settingsButton.target = self
        settingsButton.action = #selector(settingsClicked)
        newChatButton.title = L10n.t("ai.clear")
        newChatButton.bezelStyle = .rounded
        newChatButton.controlSize = .small
        newChatButton.font = AppFont.interface(11)
        newChatButton.target = self
        newChatButton.action = #selector(newChat)
        contextCheck.controlSize = .small
        contextCheck.font = AppFont.interface(11)
        modelPopup.controlSize = .small
        modelPopup.font = AppFont.interface(11)
        modelPopup.target = self
        modelPopup.action = #selector(modelPicked)
        modelPopup.toolTip = L10n.t("ai.model")
        let options = NSStackView(views: [contextCheck, NSView(), modelPopup, newChatButton])
        options.spacing = 8
        let entry = NSStackView(views: [inputScroll, sendButton, settingsButton])
        entry.spacing = 6
        entry.alignment = .bottom
        let bottom = NSStackView(views: [options, entry])
        bottom.orientation = .vertical
        bottom.alignment = .leading
        bottom.spacing = 6
        for view in [transcript, bottom] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            transcript.topAnchor.constraint(equalTo: topAnchor),
            transcript.leadingAnchor.constraint(equalTo: leadingAnchor),
            transcript.trailingAnchor.constraint(equalTo: trailingAnchor),
            transcript.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -4),
            bottom.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            bottom.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            bottom.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            options.widthAnchor.constraint(equalTo: bottom.widthAnchor),
            entry.widthAnchor.constraint(equalTo: bottom.widthAnchor),
            inputHeight,
        ])
        showWelcome()
        refreshContext()
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    // MARK: Transcript

    private func showWelcome() {
        transcript.clear()
        transcript.add(.hello, L10n.t("ai.hello"))
    }

    /// The service and model in use, for the title bar: it shows where the text goes.
    var summary: String {
        let config = store.load()
        return "\(config.provider.name.components(separatedBy: " (").first ?? config.provider.name) · \(config.model.isEmpty ? "—" : config.model)"
    }

    /// Called as the cursor moves: offers the file it is on.
    func refreshContext() {
        refreshModels()
        currentContext = contextProvider?()
        if let currentContext {
            contextCheck.title = L10n.t("ai.context", currentContext.name)
            contextCheck.isEnabled = true
        } else {
            contextCheck.title = L10n.t("ai.contextNone")
            contextCheck.state = .off
            contextCheck.isEnabled = false
        }
        onConfigChange?(summary)
    }

    // MARK: Actions

    @objc private func settingsClicked() { onSettings?() }

    @objc private func newChat() {
        stop()
        history = []
        showWelcome()
    }

    func configChanged() {
        refreshModels()
        onConfigChange?(summary)
    }

    // MARK: Model

    /// The models to switch between: the one in use, the service's own list, and the suggestions.
    private func refreshModels() {
        let config = store.load()
        let choices = AIProviders.choices(for: config, fetched: store.fetchedModels(for: config.providerID), working: store.workingModels(for: config.providerID), own: store.ownModels(for: config.providerID))
        if modelPopup.itemTitles.filter({ !$0.isEmpty && $0 != L10n.t("ai.otherModel") }) != choices {
            modelPopup.removeAllItems()
            modelPopup.addItems(withTitles: choices)
            modelPopup.menu?.addItem(.separator())
            modelPopup.addItem(withTitle: L10n.t("ai.otherModel"))
        }
        modelPopup.selectItem(withTitle: config.model)
        // Once per service per run the real list is fetched, so names that were retired drop out of the menu.
        guard config.isReady, Self.listedThisRun.insert(config.providerID).inserted else { return }
        Task { @MainActor [weak self] in
            guard let names = try? await AIClient(config: config).models(), !names.isEmpty else { return }
            self?.store.setFetchedModels(names, for: config.providerID)
            // The first time, each model gets a tiny request, so the menu holds only models that answer; a model that
            // does not (retired, or out of free quota) is replaced by one that does.
            if self?.store.workingModels(for: config.providerID).isEmpty == true {
                // Only the best few are tried, so a first run costs a handful of tiny requests.
                let found = Array(await AIClient.working(among: AIProviders.top(names, count: 8), config: config).prefix(AIProviders.maxChoices))
                if !found.isEmpty, let self {
                    self.store.setWorkingModels(found, for: config.providerID)
                    if !found.contains(config.model), !names.contains(config.model), !self.store.ownModels(for: config.providerID).contains(config.model), let better = AIProviders.preferred(from: found) {
                        var changed = self.store.load()
                        changed.model = better
                        self.store.save(changed)
                    }
                }
            }
            self?.refreshModels()
            if let summary = self?.summary { self?.onConfigChange?(summary) }
        }
    }

    @objc private func modelPicked() {
        guard let title = modelPopup.titleOfSelectedItem else { return }
        let config = store.load()
        if title == L10n.t("ai.otherModel") {
            modelPopup.selectItem(withTitle: config.model)
            return askForModel(config)
        }
        use(model: title, provider: config.providerID)
    }

    func use(model: String, provider: String) {
        store.setModel(model, for: provider)
        refreshModels()
        onConfigChange?(summary)
    }

    /// Every model the service lists, in one box that also takes a typed name.
    private func askForModel(_ config: AIConfig) {
        let box = NSComboBox(frame: NSRect(x: 0, y: 0, width: 320, height: 26))
        box.completes = true
        box.numberOfVisibleItems = 12
        let listed = AIClient.chatModels(store.fetchedModels(for: config.providerID), provider: config.providerID)
        box.addItems(withObjectValues: listed.isEmpty ? config.provider.suggestedModels : listed)
        let alert = NSAlert()
        alert.messageText = L10n.t("ai.otherModelTitle")
        alert.informativeText = L10n.t("ai.otherModelHint")
        alert.accessoryView = box
        alert.addButton(withTitle: L10n.t("common.ok"))
        alert.addButton(withTitle: L10n.t("common.cancel"))
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            let name = box.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let self, response == .alertFirstButtonReturn, !name.isEmpty else { return }
            self.store.addOwnModel(name, for: config.providerID)
            self.use(model: name, provider: config.providerID)
        }
        if let window {
            alert.beginSheetModal(for: window, completionHandler: finish)
            alert.window.makeFirstResponder(box)
        } else {
            finish(alert.runModal())
        }
    }

    override func layout() {
        super.layout()
        fitInput()
    }

    /// The box grows with what is typed, up to eight lines, then scrolls.
    private func fitInput() {
        guard let layout = input.layoutManager, let container = input.textContainer else { return }
        layout.ensureLayout(for: container)
        let line = layout.defaultLineHeight(for: input.font ?? AppFont.interface(AppFont.size))
        let inset = input.textContainerInset.height * 2
        let height = ceil(min(line * 8, max(line, layout.usedRect(for: container).height)) + inset)
        if inputHeight.constant != height { inputHeight.constant = height }
    }

    private func stop() {
        answering?.cancel()
        answering = nil
        sendButton.title = L10n.t("ai.send")
    }

    @objc private func sendClicked() {
        if answering != nil {
            stop()
            return
        }
        let question = input.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        let config = store.load()
        guard config.isReady else {
            transcript.add(.error, L10n.t("ai.notReady"))
            onSettings?()
            return
        }
        input.string = ""
        fitInput()
        if history.isEmpty { transcript.clear() }
        var sent = question
        if contextCheck.state == .on, let currentContext {
            sent = "File: \(currentContext.name)\n```\n\(currentContext.text.prefix(Self.contextLimit))\n```\n\n\(question)"
        }
        transcript.add(.user, question, detail: sent == question ? "" : currentContext?.name ?? "")
        let answer = transcript.add(.assistant, "", detail: config.model, writing: true)
        history.append(AIMessage(.user, sent))
        let messages = [AIMessage(.system, Self.systemPrompt)] + history
        sendButton.title = L10n.t("ai.stop")
        var reply = ""
        var model = config.model
        answering = Task { @MainActor [weak self] in
            var failure: String?
            do {
                for try await piece in AIFallback.stream(messages, config: config, switched: { [weak self] note, next in
                    model = next
                    self?.transcript.add(.notice, note, before: answer)
                    self?.transcript.update(answer, text: reply, detail: next, writing: true)
                    self?.configChanged()
                }) {
                    reply += piece
                    self?.transcript.update(answer, text: reply, writing: true)
                }
            } catch {
                if !(error is CancellationError) { failure = error.localizedDescription }
            }
            guard let self else { return }
            // A stopped or failed answer is kept as far as it got, so the next question still follows from it.
            if !reply.isEmpty {
                self.history.append(AIMessage(.assistant, reply))
                self.transcript.update(answer, text: reply, detail: model, writing: false)
            } else {
                if !self.history.isEmpty { self.history.removeLast() }
                self.transcript.remove(answer)
                if failure == nil, !Task.isCancelled { self.transcript.add(.notice, L10n.t("ai.empty")) }
            }
            if let failure { self.transcript.add(.error, failure) }
            // A new chat may have begun while this one was stopping.
            guard !Task.isCancelled else { return }
            self.answering = nil
            self.sendButton.title = L10n.t("ai.send")
        }
    }

    deinit { answering?.cancel() }
}

/// The question box: several lines, Enter sends, Shift+Enter or Option+Enter starts a new line.
final class ChatInputView: NSTextView {
    var placeholder = ""
    var onSend: (() -> Void)?
    var onEscape: (() -> Void)?
    var onChange: (() -> Void)?

    convenience init() {
        self.init(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        textContainerInset = NSSize(width: 4, height: 6)
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        minSize = .zero
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textContainer?.widthTracksTextView = true
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch event.keyCode {
        case 36, 76:
            if hasMarkedText() {
                super.keyDown(with: event)
            } else if flags.contains(.shift) || flags.contains(.option) {
                insertNewlineIgnoringFieldEditor(nil)
            } else {
                onSend?()
            }
        case 53:
            onEscape?()
        default:
            super.keyDown(with: event)
        }
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
        onChange?()
    }

    override var string: String {
        didSet {
            needsDisplay = true
            onChange?()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let padding = textContainer?.lineFragmentPadding ?? 5
        let origin = NSPoint(x: textContainerInset.width + padding, y: textContainerInset.height)
        (placeholder as NSString).draw(at: origin, withAttributes: [.font: font ?? AppFont.interface(AppFont.size), .foregroundColor: NSColor.placeholderTextColor])
    }
}
