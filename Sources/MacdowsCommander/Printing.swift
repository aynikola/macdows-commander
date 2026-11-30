import AppKit
import PDFKit
import WebKit

/// The print dialog for the kinds of things the app shows.
enum Printing {
    /// Replaced in tests, so that no dialog opens.
    static var run: (NSPrintOperation, NSWindow?) -> Void = { operation, window in
        if let window {
            operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
        } else {
            operation.run()
        }
    }

    static func info() -> NSPrintInfo {
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.topMargin = 36
        info.bottomMargin = 36
        info.leftMargin = 36
        info.rightMargin = 36
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        return info
    }

    /// A picture on one page, turned to the paper that suits it.
    static func image(_ image: NSImage, title: String, window: NSWindow?) {
        let info = info()
        info.orientation = image.size.width > image.size.height ? .landscape : .portrait
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        let view = NSImageView(frame: info.imageablePageBounds)
        view.image = image
        view.imageScaling = .scaleProportionallyUpOrDown
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.jobTitle = title
        run(operation, window)
    }

    static func pdf(_ url: URL, window: NSWindow?) -> Bool {
        guard let document = PDFDocument(url: url),
              let operation = document.printOperation(for: info(), scalingMode: .pageScaleDownToFit, autoRotate: true) else { return false }
        operation.jobTitle = url.lastPathComponent
        run(operation, window)
        return true
    }

    static func text(_ content: NSAttributedString, title: String, window: NSWindow?) {
        let info = info()
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        view.appearance = NSAppearance(named: .aqua)
        view.textStorage?.setAttributedString(content)
        view.sizeToFit()
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.jobTitle = title
        run(operation, window)
    }

    static func plain(_ text: String, title: String, window: NSWindow?) {
        self.text(NSAttributedString(string: text, attributes: [.font: NSFont.monospacedSystemFont(ofSize: 10, weight: .regular), .foregroundColor: NSColor.black]), title: title, window: window)
    }

    static func web(_ webView: WKWebView, title: String, window: NSWindow?) {
        let operation = webView.printOperation(with: info())
        operation.jobTitle = title
        // Without a size the web view's print view comes out empty.
        operation.view?.frame = webView.bounds
        run(operation, window)
    }
}
