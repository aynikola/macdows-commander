import AppKit
import MacdowsCore
import WebKit

/// The conversation of the AI pane, drawn as a page: your words in bubbles on the right, the answers formatted on the left.
final class ChatTranscriptView: NSView, WKNavigationDelegate {
    enum Kind: Equatable {
        case hello, user, assistant, notice, error
    }

    struct Item {
        let id: Int
        let kind: Kind
        var text: String
        /// For an answer, who wrote it; for a question, the name of the file sent along.
        var detail = ""
        /// An answer that is still arriving.
        var writing = false
    }

    private(set) var items: [Item] = []
    let web: WKWebView
    private var nextID = 0
    private var loaded = false
    private var changed = Set<Int>()
    private var flushPlanned = false

    override init(frame: NSRect) {
        let configuration = WKWebViewConfiguration()
        // Nothing in an answer may run; the app itself still updates the page.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        web = WKWebView(frame: frame, configuration: configuration)
        super.init(frame: frame)
        web.navigationDelegate = self
        web.translatesAutoresizingMaskIntoConstraints = false
        addSubview(web)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: topAnchor),
            web.leadingAnchor.constraint(equalTo: leadingAnchor),
            web.trailingAnchor.constraint(equalTo: trailingAnchor),
            web.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: .themeChanged, object: nil)
        reload()
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    // MARK: Messages

    @discardableResult
    func add(_ kind: Kind, _ text: String, detail: String = "", writing: Bool = false, before: Int? = nil) -> Int {
        nextID += 1
        let item = Item(id: nextID, kind: kind, text: text, detail: detail, writing: writing)
        if let before, let index = items.firstIndex(where: { $0.id == before }) {
            items.insert(item, at: index)
        } else {
            items.append(item)
        }
        if loaded {
            let anchor = before.map { "document.getElementById('m\($0)')" } ?? "null"
            run("var log=document.getElementById('log');var box=document.createElement('div');box.innerHTML=\(Self.quoted(Self.html(for: item)));log.insertBefore(box.firstChild,\(anchor));window.scrollTo(0,document.body.scrollHeight);")
        }
        return item.id
    }

    func update(_ id: Int, text: String, detail: String? = nil, writing: Bool) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        items[index].text = text
        items[index].writing = writing
        if let detail { items[index].detail = detail }
        changed.insert(id)
        // Answers arrive in many small pieces; the page is redrawn a few times a second, not for each one.
        if !writing { return flush() }
        guard !flushPlanned else { return }
        flushPlanned = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in self?.flush() }
    }

    func remove(_ id: Int) {
        items.removeAll { $0.id == id }
        changed.remove(id)
        if loaded { run("var old=document.getElementById('m\(id)');if(old)old.remove();") }
    }

    func clear() {
        items = []
        changed = []
        if loaded { run("document.getElementById('log').innerHTML='';") }
    }

    private func flush() {
        flushPlanned = false
        guard loaded else { return }
        for item in items where changed.contains(item.id) {
            // Someone reading further up is not pulled back down.
            run("var old=document.getElementById('m\(item.id)');if(old){var end=window.innerHeight+window.scrollY>=document.body.scrollHeight-60;old.outerHTML=\(Self.quoted(Self.html(for: item)));if(end)window.scrollTo(0,document.body.scrollHeight);}")
        }
        changed = []
    }

    private func run(_ script: String) {
        web.evaluateJavaScript("(function(){\(script)})()", completionHandler: nil)
    }

    private static func quoted(_ text: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [text])) ?? Data("[\"\"]".utf8)
        return String(String(decoding: data, as: UTF8.self).dropFirst().dropLast())
    }

    // MARK: The page

    static func html(for item: Item) -> String {
        let escape = Markdown.escape
        let id = "m\(item.id)"
        switch item.kind {
        case .hello:
            return "<div id=\"\(id)\" class=\"hello\"><div class=\"spark\">✦</div>\(escape(item.text))</div>"
        case .user:
            let file = item.detail.isEmpty ? "" : "<div class=\"file\">📎 \(escape(item.detail))</div>"
            return "<div id=\"\(id)\" class=\"user\">\(file)<div class=\"bubble\">\(escape(item.text))</div></div>"
        case .assistant:
            let name = item.detail.isEmpty ? "" : "<span class=\"who\">✦ \(escape(item.detail))</span>"
            var body = item.text.isEmpty && item.writing ? "<div class=\"dots\"><i></i><i></i><i></i></div>" : Markdown.safeHTML(item.text)
            // Each block of code gets its own copy link above it.
            var blocks = 0
            while let range = body.range(of: "<pre><code") {
                body.replaceSubrange(range, with: "<div class=\"code\"><a href=\"mc-copy:\(item.id)/\(blocks)\">\(escape(L10n.t("ai.copy")))</a></div><PRE><code")
                blocks += 1
            }
            body = body.replacingOccurrences(of: "<PRE>", with: "<pre>")
            let copy = item.writing || item.text.isEmpty ? "" : "<a class=\"all\" href=\"mc-copy:\(item.id)\">\(escape(L10n.t("ai.copy")))</a>"
            return "<div id=\"\(id)\" class=\"ai\"><div class=\"head\">\(name)\(copy)</div><div class=\"card\">\(body)</div></div>"
        case .notice:
            return "<div id=\"\(id)\" class=\"notice\">\(escape(item.text))</div>"
        case .error:
            return "<div id=\"\(id)\" class=\"error\">⚠︎ \(escape(item.text).replacingOccurrences(of: "\n", with: "<br>"))</div>"
        }
    }

    /// The code blocks of a Markdown text, in order, as they are to be pasted.
    static func codeBlocks(_ text: String) -> [String] {
        let html = Markdown.safeHTML(text)
        return html.components(separatedBy: "<pre><code").dropFirst().compactMap { part in
            guard let open = part.firstIndex(of: ">"), let close = part.range(of: "</code></pre>") else { return nil }
            var code = String(part[part.index(after: open)..<close.lowerBound])
            if code.hasSuffix("\n") { code.removeLast() }
            return code.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&")
        }
    }

    private static func css(_ color: NSColor) -> String {
        guard let c = Theme.resolved(color).usingColorSpace(.sRGB) else { return "#888" }
        return String(format: "#%02x%02x%02x", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }

    private func page() -> String {
        let size = Int(AppFont.size)
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
        <style>
        body { margin: 0; padding: 12px; background: \(Self.css(Theme.background)); color: \(Self.css(Theme.text));
               font: \(size)px/1.5 -apple-system, sans-serif; overflow-wrap: anywhere; -webkit-user-select: text; }
        a { color: \(Self.css(Theme.accent)); }
        .hello { text-align: center; color: \(Self.css(Theme.secondaryText)); margin: 24px 16px; }
        .spark { font-size: 28px; color: \(Self.css(Theme.accent)); }
        .user { display: flex; flex-direction: column; align-items: flex-end; margin: 14px 0; }
        .user .bubble { background: \(Self.css(Theme.accent)); color: \(Self.css(Theme.onAccent)); white-space: pre-wrap;
                        padding: 8px 13px; border-radius: 16px 16px 4px 16px; max-width: 85%; }
        .file { font-size: .85em; color: \(Self.css(Theme.secondaryText)); margin-bottom: 3px; }
        .ai { margin: 14px 0; }
        .head { display: flex; justify-content: space-between; gap: 8px; font-size: .8em; color: \(Self.css(Theme.secondaryText)); margin: 0 4px 3px; min-height: 1.2em; }
        .head a, .code a { text-decoration: none; }
        .all { margin-left: auto; }
        .card { background: \(Self.css(Theme.surface)); border: 1px solid \(Self.css(Theme.border)); border-radius: 4px 14px 14px 14px; padding: 10px 14px; }
        .card > :first-child { margin-top: 0; } .card > :last-child { margin-bottom: 0; }
        p, ul, ol, pre, blockquote, .table-wrapper { margin: .6em 0; }
        h1, h2, h3, h4, h5, h6 { margin: .9em 0 .4em; line-height: 1.3; }
        h1 { font-size: 1.35em; } h2 { font-size: 1.2em; } h3, h4, h5, h6 { font-size: 1.05em; }
        ul, ol { padding-left: 1.5em; } li { margin: .2em 0; }
        code { font: .9em ui-monospace, Menlo, monospace; background: \(Self.css(Theme.background)); padding: 1px 4px; border-radius: 4px; }
        .code { text-align: right; font-size: .8em; margin-bottom: -.5em; }
        pre { background: \(Self.css(Theme.background)); border: 1px solid \(Self.css(Theme.border)); border-radius: 8px; padding: 9px 11px; overflow-x: auto; }
        pre code { background: none; padding: 0; overflow-wrap: normal; }
        blockquote { border-left: 3px solid \(Self.css(Theme.accent)); margin-left: 0; padding-left: 10px; color: \(Self.css(Theme.secondaryText)); }
        .table-wrapper { overflow-x: auto; } table { border-collapse: collapse; }
        th, td { border: 1px solid \(Self.css(Theme.border)); padding: 4px 8px; text-align: left; overflow-wrap: normal; }
        hr { border: 0; border-top: 1px solid \(Self.css(Theme.border)); }
        .notice { text-align: center; font-size: .85em; color: \(Self.css(Theme.warning)); margin: 8px 0; }
        .error { border: 1px solid \(Self.css(Theme.warning)); color: \(Self.css(Theme.warning)); border-radius: 10px; padding: 8px 12px; margin: 10px 0; }
        .dots i { display: inline-block; width: 7px; height: 7px; margin-right: 4px; border-radius: 50%; background: \(Self.css(Theme.secondaryText)); animation: blink 1.2s infinite; }
        .dots i:nth-child(2) { animation-delay: .2s; } .dots i:nth-child(3) { animation-delay: .4s; }
        @keyframes blink { 0%, 80%, 100% { opacity: .25; } 40% { opacity: 1; } }
        </style></head><body><div id="log">\(items.map(Self.html(for:)).joined())</div></body></html>
        """
    }

    @objc func reload() {
        loaded = false
        changed = []
        web.loadHTMLString(page(), baseURL: nil)
    }

    // MARK: Web view

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        // Whatever arrived while the page was loading is drawn now.
        run("document.getElementById('log').innerHTML=\(Self.quoted(items.map(Self.html(for:)).joined()));window.scrollTo(0,document.body.scrollHeight);")
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard action.navigationType == .linkActivated, let url = action.request.url else {
            return decisionHandler(action.navigationType == .other ? .allow : .cancel)
        }
        decisionHandler(.cancel)
        if url.scheme == "mc-copy" {
            copy(String(url.absoluteString.dropFirst("mc-copy:".count)))
        } else if ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") {
            NSWorkspace.shared.open(url)
        }
    }

    /// "7" copies the whole answer, "7/1" its second block of code.
    func copy(_ what: String, to pasteboard: NSPasteboard = .general) {
        let parts = what.split(separator: "/").compactMap { Int($0) }
        guard let id = parts.first, let item = items.first(where: { $0.id == id }) else { return }
        var text = item.text
        if parts.count > 1 {
            let blocks = Self.codeBlocks(item.text)
            guard parts[1] < blocks.count else { return }
            text = blocks[parts[1]]
        }
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        run("var link=document.querySelector('a[href=\"mc-copy:\(what)\"]');if(link)link.textContent=\(Self.quoted(L10n.t("ai.copied")));")
    }
}
