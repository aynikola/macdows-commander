import AppKit
import WebKit

/// Option+F1. The text lives in Resources/<language>.lproj/Manual.txt, so translating it needs no code.
/// Lines starting with "# " and "## " are headings, and "keys | meaning" lines form a two-column table.
/// scripts/build-app.sh turns it into a page with clips (Help/<language>/index.html); without that page,
/// as when run from the source tree, the plain text is shown.
final class HelpWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate {
    private static var shared: HelpWindowController?

    static func show() {
        let controller = shared ?? HelpWindowController()
        shared = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    private final class EscapeWindow: NSWindow {
        override func cancelOperation(_ sender: Any?) { close() }
    }

    private init() {
        let window = EscapeWindow(contentRect: NSRect(x: 0, y: 0, width: Self.page() == nil ? 760 : 1060, height: 780), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = L10n.t("help.title")
        window.center()
        Theme.apply(to: window)
        super.init(window: window)
        window.delegate = self

        if let page = Self.page() {
            let configuration = WKWebViewConfiguration()
            // The clips are silent and start as they scroll into view.
            configuration.mediaTypesRequiringUserActionForPlayback = []
            let web = WKWebView(frame: .zero, configuration: configuration)
            web.navigationDelegate = self
            web.setValue(false, forKey: "drawsBackground")
            web.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
            window.contentView = web
            window.makeFirstResponder(web)
            return
        }
        let scroll = NSTextView.scrollableTextView()
        if let text = scroll.documentView as? NSTextView {
            text.isEditable = false
            text.backgroundColor = Theme.background
            text.textContainerInset = NSSize(width: 18, height: 14)
            text.textStorage?.setAttributedString(Self.render(Self.manualText()))
            window.makeFirstResponder(text)
        }
        window.contentView = scroll
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    /// The help page of the chosen language inside the app, English when there is none.
    static func page() -> URL? {
        for code in [L10n.language, "en"] {
            if let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Help/\(code)") { return url }
        }
        return nil
    }

    /// The page and its clips stay inside; web links open in the browser.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else { return decisionHandler(.cancel) }
        if url.isFileURL { return decisionHandler(.allow) }
        if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") { NSWorkspace.shared.open(url) }
        decisionHandler(.cancel)
    }

    func windowWillClose(_ notification: Notification) {
        // The next opening picks up a changed language or text size.
        Self.shared = nil
    }

    static func manualText() -> String {
        for code in [L10n.language, "en"] {
            if let path = L10n.resource("Manual", "txt", language: code),
               let text = try? String(contentsOfFile: path, encoding: .utf8) {
                return text
            }
        }
        return ""
    }

    static func render(_ manual: String) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let size = AppFont.size
        let keyWidth: CGFloat = size * 15
        let body = AppFont.interface(size)
        // "@video name" lines place a clip in the HTML help; this plain view leaves them out.
        for line in manual.components(separatedBy: "\n") where !line.hasPrefix("@") {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = 4
            if line.hasPrefix("## ") {
                style.paragraphSpacingBefore = 12
                result.append(NSAttributedString(string: line.dropFirst(3) + "\n", attributes: [.font: AppFont.interface(size + 2, bold: true), .foregroundColor: Theme.text, .paragraphStyle: style]))
            } else if line.hasPrefix("# ") {
                style.paragraphSpacingBefore = 18
                result.append(NSAttributedString(string: line.dropFirst(2) + "\n", attributes: [.font: AppFont.interface(size + 7, bold: true), .foregroundColor: Theme.text, .paragraphStyle: style]))
            } else if let separator = line.range(of: " | ") {
                style.tabStops = [NSTextTab(textAlignment: .left, location: keyWidth)]
                style.headIndent = keyWidth
                result.append(NSAttributedString(string: String(line[..<separator.lowerBound]), attributes: [.font: NSFont(name: AppFont.monoFamily, size: size - 1) ?? .monospacedSystemFont(ofSize: size - 1, weight: .regular), .foregroundColor: Theme.accent, .paragraphStyle: style]))
                result.append(NSAttributedString(string: "\t" + line[separator.upperBound...] + "\n", attributes: [.font: body, .foregroundColor: Theme.text, .paragraphStyle: style]))
            } else if !line.trimmingCharacters(in: .whitespaces).isEmpty {
                let text = NSMutableAttributedString(string: line + "\n", attributes: [.font: body, .foregroundColor: Theme.text, .paragraphStyle: style])
                // Addresses in the manual open in the browser.
                if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
                    for match in detector.matches(in: line, range: NSRange(location: 0, length: (line as NSString).length)) {
                        guard let url = match.url else { continue }
                        text.addAttributes([.link: url, .foregroundColor: Theme.accent], range: match.range)
                    }
                }
                result.append(text)
            }
        }
        return result
    }
}
