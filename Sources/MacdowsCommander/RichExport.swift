import AppKit
import ImageIO
import MacdowsCore
import WebKit

/// Saving a Write document in a format it is not edited in: PDF, Word and Pages. The document itself stays as it was.
extension RichEditorController {
    static let exportExtensions = ["pdf", "docx", "pages"]
    static let saveFormats: [(title: String, ext: String)] = [("HTML (.html)", "html"), ("Markdown (.md)", "md"), ("PDF (.pdf)", "pdf"), ("Word (.docx)", "docx"), ("Pages (.pages)", "pages")]

    /// Writes the open page to a local file. The extension of `url` says which format.
    func export(to url: URL, completion: @escaping (Error?) -> Void) {
        let work = { [weak self] in
            guard let self else { return }
            switch url.pathExtension.lowercased() {
            case "pdf": self.writePDF(to: url, completion: completion)
            case "docx": self.writeDocx(to: url, completion: completion)
            case "pages": self.writePages(to: url, completion: completion)
            default: completion(CocoaError(.fileWriteUnsupportedScheme))
            }
        }
        // What was typed in the code view has to reach the page first.
        if isShowingSource { toggleSource(completion: work) } else { work() }
    }

    private static let printStyle = "(() => { let s = document.getElementById('mc-print'); if (!s) { s = document.createElement('style'); s.id = 'mc-print'; s.textContent = '@media print { * { -webkit-print-color-adjust: exact !important; } body { padding: 0 !important; max-width: none !important; } }'; document.head.appendChild(s); } })()"

    func printDocument() {
        let work = { [weak self] in
            guard let self else { return }
            self.evaluate(Self.printStyle) { _ in
                Printing.web(self.webView, title: self.window?.title ?? "", window: self.window)
            }
        }
        if isShowingSource { toggleSource(completion: work) } else { work() }
    }

    private func writePDF(to url: URL, completion: @escaping (Error?) -> Void) {
        guard let window else { return completion(CocoaError(.fileWriteUnknown)) }
        evaluate(Self.printStyle) { [weak self] _ in
            guard let self else { return }
            try? FileManager.default.removeItem(at: url)
            let info = Printing.info()
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
            let operation = self.webView.printOperation(with: info)
            operation.showsPrintPanel = false
            operation.showsProgressPanel = false
            operation.view?.frame = self.webView.bounds
            let done = PrintDone { success in
                completion(success && FileManager.default.fileExists(atPath: url.path) ? nil : CocoaError(.fileWriteUnknown))
            }
            operation.runModal(for: window, delegate: done, didRun: #selector(PrintDone.printOperation(_:didRun:context:)), contextInfo: nil)
            // The operation does not keep its delegate.
            objc_setAssociatedObject(operation, &PrintDone.key, done, .OBJC_ASSOCIATION_RETAIN)
        }
    }

    /// The page described block by block, which the Word writer turns into a document.
    private static let blocksScript = """
    (() => {
      const hex = c => { const m = c.match(/rgba?\\((\\d+), (\\d+), (\\d+)(?:, ([\\d.]+))?/); if (!m || m[4] === '0') return null;
        return [1,2,3].map(i => Number(m[i]).toString(16).padStart(2,'0')).join('').toUpperCase(); };
      const root = document.querySelector('article.theme-balmy') || document.body;
      const isBlock = n => n.nodeType === 1 && /^(P|DIV|H[1-6]|UL|OL|LI|TABLE|BLOCKQUOTE|PRE|HR|SECTION|ARTICLE|HEADER|FOOTER|MAIN|NAV|ASIDE|FIGURE)$/.test(n.tagName);
      const base = hex(getComputedStyle(root).color);
      const runs = (node, style, out) => {
        if (node.nodeType === 3) { const t = node.textContent.replace(/\\s+/g, ' '); if (t) out.push(Object.assign({text: t}, style)); return out; }
        if (node.nodeType !== 1 || /^(SCRIPT|STYLE)$/.test(node.tagName)) return out;
        if (node.tagName === 'BR') { out.push(Object.assign({text: '\\n'}, style)); return out; }
        if (node.tagName === 'IMG') { out.push({image: node.getAttribute('src') || '', width: node.width * 0.75 || null, height: node.height * 0.75 || null}); return out; }
        const next = Object.assign({}, style);
        const tag = node.tagName;
        if (tag === 'B' || tag === 'STRONG') next.bold = true;
        if (tag === 'I' || tag === 'EM') next.italic = true;
        if (tag === 'U') next.underline = true;
        if (tag === 'CODE') next.code = true;
        if (tag === 'A' && /^(https?|mailto):/i.test(node.getAttribute('href') || '')) next.link = node.getAttribute('href');
        const color = hex(getComputedStyle(node).color);
        if (color && color !== base && tag !== 'A' && node.style.color) next.color = color;
        node.childNodes.forEach(c => runs(c, next, out));
        return out;
      };
      const trim = list => { while (list.length && list[0].text !== undefined && !list[0].text.trim()) list.shift();
        while (list.length && list[list.length-1].text !== undefined && !list[list.length-1].text.trim()) list.pop(); return list; };
      const walk = (parent, out, extra) => {
        let loose = [];
        const flush = () => { const r = trim(loose); if (r.length) out.push(Object.assign({type: 'p', runs: r}, extra)); loose = []; };
        parent.childNodes.forEach(node => {
          if (!isBlock(node)) { runs(node, {}, loose); return; }
          flush();
          const tag = node.tagName;
          if (/^H[1-6]$/.test(tag)) out.push(Object.assign({type: tag.toLowerCase(), runs: trim(runs(node, {}, []))}, extra));
          else if (tag === 'HR') out.push({type: 'rule'});
          else if (tag === 'PRE') out.push({type: 'code', runs: [{text: node.textContent.replace(/\\n$/, '')}]});
          else if (tag === 'UL' || tag === 'OL') list(node, out, 0);
          else if (tag === 'TABLE') out.push({type: 'table', rows: Array.from(node.rows).map(row => Array.from(row.cells).map(cell => {
              const inner = []; walk(cell, inner, cell.tagName === 'TH' ? {} : {});
              if (cell.tagName === 'TH') inner.forEach(b => (b.runs || []).forEach(r => r.bold = true));
              return inner; }))});
          else if (tag === 'BLOCKQUOTE') { const inner = []; walk(node, inner, extra); inner.forEach(b => { if (b.type === 'p') b.type = 'quote'; out.push(b); }); }
          else { const fill = /callout-box|rect-header/.test(node.className) ? hex(getComputedStyle(node).backgroundColor) : null;
            const inner = []; walk(node, inner, extra);
            if (fill) inner.forEach(b => { b.fill = fill; if (/rect-header/.test(node.className)) (b.runs || []).forEach(r => r.bold = true); });
            if (!inner.length && tag === 'P') inner.push({type: 'p', runs: []});
            out.push(...inner); }
        });
        flush();
        return out;
      };
      const list = (node, out, level) => {
        const type = node.tagName === 'OL' ? 'number' : 'bullet';
        Array.from(node.children).forEach(item => {
          const own = [], nested = [];
          item.childNodes.forEach(c => (c.nodeType === 1 && /^(UL|OL)$/.test(c.tagName)) ? nested.push(c) : runs(c, {}, own));
          out.push({type, level, runs: trim(own)});
          nested.forEach(n => list(n, out, level + 1));
        });
      };
      return JSON.stringify(walk(root, [], {}));
    })()
    """

    private func writeDocx(to url: URL, completion: @escaping (Error?) -> Void) {
        evaluate(Self.blocksScript) { [weak self] result in
            guard let self else { return }
            do {
                guard let json = (result as? String)?.data(using: .utf8) else { throw CocoaError(.fileReadCorruptFile) }
                let blocks = try JSONDecoder().decode([DocxBlock].self, from: json)
                let folder = URL(fileURLWithPath: self.localFolder ?? "/", isDirectory: true)
                let isLocal = self.localFolder != nil
                try DocxWriter.write(blocks, to: url) { Self.picture($0, folder: folder, isLocal: isLocal) }
                completion(nil)
            } catch {
                completion(error)
            }
        }
    }

    /// Pictures inside the document or next to it. Ones on the web are not fetched.
    static func picture(_ address: String, folder: URL, isLocal: Bool) -> (data: Data, width: Double, height: Double)? {
        var data: Data?
        if address.hasPrefix("data:") {
            if let comma = address.firstIndex(of: ",") { data = Data(base64Encoded: String(address[address.index(after: comma)...]), options: .ignoreUnknownCharacters) }
        } else if isLocal, !address.contains("://") {
            let path = address.removingPercentEncoding ?? address
            data = try? Data(contentsOf: path.hasPrefix("/") ? URL(fileURLWithPath: path) : folder.appendingPathComponent(path))
        }
        guard var bytes = data, let source = CGImageSourceCreateWithData(bytes as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        // Word reads PNG, JPEG and GIF; anything else goes in as PNG.
        if !bytes.starts(with: [0x89, 0x50]), !bytes.starts(with: [0xFF, 0xD8]), !bytes.starts(with: [0x47, 0x49]) {
            guard let png = ImageOps.encode(image, as: .png) else { return nil }
            bytes = png
        }
        return (bytes, Double(image.width) * 0.75, Double(image.height) * 0.75)
    }

    /// Only Pages itself writes its format, so it is asked to open a Word copy and save it.
    private func writePages(to url: URL, completion: @escaping (Error?) -> Void) {
        guard NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iWork.Pages") != nil
                || NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Pages") != nil else {
            return completion(ExportError(L10n.t("export.noPages")))
        }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("pages-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        let docx = work.appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".docx")
        writeDocx(to: docx) { error in
            if let error { return completion(error) }
            let script = """
            on run argv
              set source to POSIX file (item 1 of argv)
              set target to POSIX file (item 2 of argv)
              tell application "Pages"
                set opened to open source
                delay 1
                save opened in target
                close opened saving no
              end tell
            end run
            """
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", script, docx.path, url.path]
            let errors = Pipe()
            process.standardError = errors
            try? FileManager.default.removeItem(at: url)
            DispatchQueue.global(qos: .userInitiated).async {
                var failure: Error?
                do {
                    try process.run()
                    let said = errors.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    if process.terminationStatus != 0 || !FileManager.default.fileExists(atPath: url.path) {
                        failure = ExportError(L10n.t("export.pagesFailed") + "\n" + String(decoding: said, as: UTF8.self))
                    }
                } catch {
                    failure = error
                }
                try? FileManager.default.removeItem(at: work)
                DispatchQueue.main.async { completion(failure) }
            }
        }
    }
}

struct ExportError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

private final class PrintDone: NSObject {
    static var key = 0
    private let body: (Bool) -> Void
    init(_ body: @escaping (Bool) -> Void) { self.body = body }

    @objc func printOperation(_ operation: NSPrintOperation, didRun success: Bool, context: UnsafeMutableRawPointer?) {
        body(success)
    }
}
