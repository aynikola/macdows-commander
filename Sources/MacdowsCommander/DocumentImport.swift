import AppKit

/// Reads a Word or similar file as the HTML the Write editor works on: text, bold, italic, underline,
/// lists and tables. Layout, fonts and pictures are not kept, which is what "simple" means here.
enum DocumentImport {
    static let extensions: Set<String> = ["docx", "doc", "rtf", "odt"]

    static func isImportable(_ name: String) -> Bool { extensions.contains((name as NSString).pathExtension.lowercased()) }

    static func html(from url: URL) -> String? {
        let type: NSAttributedString.DocumentType
        switch url.pathExtension.lowercased() {
        case "docx": type = .officeOpenXML
        case "doc": type = .docFormat
        case "rtf": type = .rtf
        case "odt": type = .openDocument
        default: return nil
        }
        guard let text = try? NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil), text.length > 0,
              let data = try? text.data(from: NSRange(location: 0, length: text.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue]),
              let page = String(data: data, encoding: .utf8) else { return nil }
        return clean(page)
    }

    /// The body, without the classes and spans the system's export puts on everything.
    static func clean(_ page: String) -> String {
        var body = page
        if let open = body.range(of: "<body[^>]*>", options: [.regularExpression, .caseInsensitive]) {
            body = String(body[open.upperBound...])
            if let close = body.range(of: "</body>", options: [.backwards, .caseInsensitive]) { body = String(body[..<close.lowerBound]) }
        }
        for (pattern, template) in [(#"\s(class|style)="[^"]*""#, ""), (#"</?span[^>]*>"#, ""), (#"<p\s*>\s*<br>\s*</p>"#, "<p><br></p>")] {
            body = body.replacingOccurrences(of: pattern, with: template, options: [.regularExpression, .caseInsensitive])
        }
        return "\n" + body.trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }
}
