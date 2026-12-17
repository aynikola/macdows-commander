import AppKit
import AVKit
import Quartz
import WebKit

extension NSView {
    /// The pane takes the room the panel has: what is shown inside must never push the window or the panels bigger.
    func fitsAvailableRoom() {
        for orientation in [NSLayoutConstraint.Orientation.horizontal, .vertical] {
            setContentCompressionResistancePriority(.init(1), for: orientation)
            setContentHuggingPriority(.init(1), for: orientation)
        }
    }
}

/// A pane laid over the panel that is not being used: size info (Ctrl+Q), preview (⌥F3) or the AI chat (F12).
/// The keyboard stays with the other panel, so the arrow keys keep moving the cursor and the pane follows.
final class SidePaneView: NSView {
    var onClose: (() -> Void)?
    /// Shows a Share button in the title bar while set; the view is the button, for the share menu to open under.
    var onShare: ((NSView) -> Void)? {
        didSet { shareButton.isHidden = onShare == nil }
    }
    private let shareButton = NSButton()
    private let titleLabel = NSTextField(labelWithString: "")
    private let hint = NSTextField(labelWithString: "")
    private let closeButton = NSButton()
    private let body = NSView()

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        titleLabel.font = AppFont.interface(12, bold: true)
        titleLabel.textColor = Theme.onAccent
        titleLabel.lineBreakMode = .byTruncatingTail
        hint.font = AppFont.interface(11)
        hint.textColor = Theme.onAccent.withAlphaComponent(0.85)
        hint.alignment = .right
        hint.lineBreakMode = .byTruncatingHead
        titleLabel.setContentCompressionResistancePriority(.init(2), for: .horizontal)
        hint.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        closeButton.title = "✕"
        closeButton.isBordered = false
        closeButton.font = AppFont.interface(13, bold: true)
        closeButton.contentTintColor = Theme.onAccent
        closeButton.target = self
        closeButton.action = #selector(closeClicked)
        closeButton.toolTip = "Esc"
        shareButton.image = NSImage(systemSymbolName: "square.and.arrow.up", accessibilityDescription: L10n.t("share.title"))
        shareButton.isBordered = false
        shareButton.contentTintColor = Theme.onAccent
        shareButton.toolTip = L10n.t("share.title") + " (F11)"
        shareButton.target = self
        shareButton.action = #selector(shareClicked)
        shareButton.isHidden = true
        let header = NSStackView(views: [titleLabel, hint, shareButton, closeButton])
        header.translatesAutoresizingMaskIntoConstraints = false
        header.spacing = 8
        header.edgeInsets = NSEdgeInsets(top: 0, left: 10, bottom: 0, right: 8)
        header.wantsLayer = true
        header.layer?.backgroundColor = Theme.accent.cgColor
        body.translatesAutoresizingMaskIntoConstraints = false
        addSubview(header)
        addSubview(body)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 26),
            body.topAnchor.constraint(equalTo: header.bottomAnchor),
            body.leadingAnchor.constraint(equalTo: leadingAnchor),
            body.trailingAnchor.constraint(equalTo: trailingAnchor),
            body.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    var title: String {
        get { titleLabel.stringValue }
        set { titleLabel.stringValue = newValue }
    }

    /// Short text on the right of the title bar, such as the folder that is being shown.
    var detail: String {
        get { hint.stringValue }
        set { hint.stringValue = newValue }
    }

    func setBody(_ view: NSView) {
        body.subviews.forEach { $0.removeFromSuperview() }
        view.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: body.topAnchor),
            view.leadingAnchor.constraint(equalTo: body.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: body.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: body.bottomAnchor),
        ])
    }

    override func draw(_ dirtyRect: NSRect) {
        Theme.background.setFill()
        bounds.fill()
        Theme.accent.setStroke()
        let frame = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1))
        frame.lineWidth = 2
        frame.stroke()
    }

    @objc private func closeClicked() { onClose?() }
    @objc private func shareClicked() { onShare?(shareButton) }
}

/// Read-only text with a bold title and "label: value" lines.
final class InfoPaneContent: NSView {
    private let scroll = NSTextView.scrollableTextView()
    let finderButton = NSButton()

    private var text: NSTextView? { scroll.documentView as? NSTextView }

    init() {
        super.init(frame: .zero)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        finderButton.translatesAutoresizingMaskIntoConstraints = false
        finderButton.bezelStyle = .rounded
        finderButton.controlSize = .small
        finderButton.font = AppFont.interface(11)
        addSubview(scroll)
        addSubview(finderButton)
        text?.isEditable = false
        text?.drawsBackground = false
        text?.textContainerInset = NSSize(width: 12, height: 12)
        scroll.drawsBackground = false
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: finderButton.topAnchor, constant: -6),
            finderButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            finderButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    var plainText: String { text?.string ?? "" }

    func show(title: String, lines: [(String, String)]) {
        let result = NSMutableAttributedString()
        let heading = NSMutableParagraphStyle()
        heading.paragraphSpacing = 10
        result.append(NSAttributedString(string: title + "\n", attributes: [.font: AppFont.interface(AppFont.size + 4, bold: true), .foregroundColor: Theme.text, .paragraphStyle: heading]))
        let row = NSMutableParagraphStyle()
        row.paragraphSpacing = 5
        row.tabStops = [NSTextTab(textAlignment: .left, location: AppFont.size * 9)]
        row.headIndent = AppFont.size * 9
        for (label, value) in lines {
            result.append(NSAttributedString(string: label, attributes: [.font: AppFont.interface(AppFont.size - 1), .foregroundColor: Theme.hiddenText, .paragraphStyle: row]))
            result.append(NSAttributedString(string: "\t" + value + "\n", attributes: [.font: AppFont.interface(AppFont.size), .foregroundColor: Theme.text, .paragraphStyle: row]))
        }
        text?.textStorage?.setAttributedString(result)
    }
}

/// What the ⌥F3 pane shows for the file under the cursor.
final class PreviewPaneContent: NSView, WKNavigationDelegate {
    private let imageView = NSImageView()
    private let textScroll = NSTextView.scrollableTextView()
    private let player = AVPlayerView()
    private let message = NSTextField(wrappingLabelWithString: "")
    /// Pages and Office files, made when the first one comes.
    private var quickLook: QLPreviewView?

    private var textView: NSTextView? { textScroll.documentView as? NSTextView }

    /// An HTML or Markdown file is shown as the page, as F3 does, with a switch to its code.
    private var web: WKWebView?
    private let modes = NSSegmentedControl()
    private var pageText = ""
    private var textTop: NSLayoutConstraint?
    private var webTop: NSLayoutConstraint?

    enum Shown { case nothing, image, text, media, message, document, page }
    private(set) var kind = Shown.nothing
    var shownText: String { kind == .text ? textView?.string ?? "" : kind == .page ? pageText : message.stringValue }

    init() {
        super.init(frame: .zero)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        imageView.animates = true
        player.controlsStyle = .inline
        textView?.isEditable = false
        textView?.backgroundColor = Theme.background
        textView?.textColor = Theme.text
        textView?.textContainerInset = NSSize(width: 10, height: 10)
        message.textColor = Theme.hiddenText
        message.alignment = .center
        message.font = AppFont.interface(AppFont.size)
        for view in [imageView, textScroll, player, message] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.isHidden = true
            view.fitsAvailableRoom()
            addSubview(view)
        }
        modes.segmentCount = 2
        modes.setLabel(L10n.t("viewer.source"), forSegment: 0)
        modes.setLabel(L10n.t("viewer.page"), forSegment: 1)
        modes.trackingMode = .selectOne
        modes.controlSize = .small
        modes.font = AppFont.interface(11)
        modes.target = self
        modes.action = #selector(modeChanged)
        modes.refusesFirstResponder = true
        modes.translatesAutoresizingMaskIntoConstraints = false
        modes.isHidden = true
        addSubview(modes)
        NSLayoutConstraint.activate([
            modes.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            modes.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
        ])
        textTop = textScroll.topAnchor.constraint(equalTo: topAnchor, constant: 4)
        textTop?.isActive = true
        for view in [imageView, textScroll, player] as [NSView] {
            if view !== textScroll { view.topAnchor.constraint(equalTo: topAnchor, constant: 4).isActive = true }
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                view.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            ])
        }
        NSLayoutConstraint.activate([
            message.centerYAnchor.constraint(equalTo: centerYAnchor),
            message.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            message.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
        ])
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    private func only(_ view: NSView) {
        kind = view === imageView ? .image : view === textScroll ? .text : view === player ? .media : view === web ? .page : .message
        if view !== player { player.player?.pause() }
        quickLook?.isHidden = true
        for other in [imageView, textScroll, player, message] as [NSView] { other.isHidden = other !== view }
        if view !== web {
            web?.removeFromSuperview()
            web = nil
        }
        if kind != .page { modes.isHidden = true }
        textTop?.constant = 4
    }

    func show(page: TextViewerController.PageView, source text: String) {
        pageText = text
        web?.removeFromSuperview()
        let configuration = WKWebViewConfiguration()
        // Looked at only: scripts in the file do not run.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.setURLSchemeHandler(DocumentFilesHandler(source: page.source, queue: page.queue), forURLScheme: DocumentFilesHandler.scheme)
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = self
        view.translatesAutoresizingMaskIntoConstraints = false
        view.fitsAvailableRoom()
        addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: topAnchor, constant: 30),
            view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            view.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
        var base = URLComponents()
        base.scheme = DocumentFilesHandler.scheme
        base.host = "doc"
        base.path = page.folder.hasSuffix("/") ? page.folder : page.folder + "/"
        view.loadHTMLString(page.html, baseURL: base.url)
        web = view
        textView?.font = AppFont.mono
        textView?.string = text
        textView?.scrollToBeginningOfDocument(nil)
        only(view)
        modes.isHidden = false
        textTop?.constant = 30
        let showsPage = UserDefaults.standard.object(forKey: TextViewerController.showsPageKey) as? Bool ?? true
        modes.selectedSegment = showsPage ? 1 : 0
        applyMode()
    }

    @objc private func modeChanged() {
        UserDefaults.standard.set(modes.selectedSegment == 1, forKey: TextViewerController.showsPageKey)
        applyMode()
    }

    private func applyMode() {
        let page = modes.selectedSegment == 1
        web?.isHidden = !page
        textScroll.isHidden = page
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.navigationType == .linkActivated, let url = action.request.url else { return decisionHandler(.allow) }
        if url.scheme == DocumentFilesHandler.scheme, url.fragment != nil { return decisionHandler(.allow) }
        if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
        decisionHandler(.cancel)
    }

    func show(image: NSImage) {
        imageView.image = image
        only(imageView)
    }

    func show(text: String, monospaced: Bool = true) {
        textView?.font = monospaced ? AppFont.mono : AppFont.interface(AppFont.size)
        textView?.string = text
        textView?.scrollToBeginningOfDocument(nil)
        only(textScroll)
    }

    func show(media url: URL) {
        player.player?.pause()
        player.player = AVPlayer(url: url)
        only(player)
    }

    func show(message text: String) {
        message.stringValue = text
        only(message)
    }

    func show(document url: URL) {
        if quickLook == nil, let view = QLPreviewView(frame: bounds, style: .compact) {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.shouldCloseWithWindow = false
            view.fitsAvailableRoom()
            addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: topAnchor, constant: 4),
                view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                view.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            ])
            quickLook = view
        }
        guard let quickLook else { return }
        only(message)
        message.isHidden = true
        kind = .document
        quickLook.isHidden = false
        quickLook.previewItem = url as NSURL
    }

    func stop() {
        web?.removeFromSuperview()
        web = nil
        player.player?.pause()
        player.player = nil
        quickLook?.close()
        quickLook?.removeFromSuperview()
        quickLook = nil
    }
}
