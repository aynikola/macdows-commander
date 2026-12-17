import AppKit
import PDFKit
import WebKit

/// The find bar a viewer shows under its buttons: a field, previous and next. Return finds the next match,
/// Shift+Return the previous one, Esc closes the bar.
final class FindBar: NSView, NSSearchFieldDelegate {
    /// Looks for the text and says whether it was found. Wraps around at the end.
    var onSearch: ((_ text: String, _ backwards: Bool, _ done: @escaping (Bool) -> Void) -> Void)?
    var onClose: (() -> Void)?
    let field = NSSearchField()
    private let message = NSTextField(labelWithString: "")
    private lazy var height = heightAnchor.constraint(equalToConstant: 0)

    /// The text field has the cursor, so keys are its own.
    var isEditing: Bool { (field.window?.firstResponder as? NSTextView)?.delegate === field }

    init() {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        field.placeholderString = L10n.t("find.placeholder")
        field.controlSize = .small
        field.font = AppFont.interface(12)
        field.delegate = self
        field.sendsSearchStringImmediately = true
        field.widthAnchor.constraint(equalToConstant: 220).isActive = true
        message.font = AppFont.interface(11)
        message.textColor = .secondaryLabelColor
        let previous = ImageEditUI.button("◀", tip: "⇧↩", self, #selector(previousClicked))
        let next = ImageEditUI.button("▶", tip: "↩", self, #selector(nextClicked))
        let close = ImageEditUI.button("✕", tip: "Esc", self, #selector(closeClicked))
        let row = NSStackView(views: [field, previous, next, message, NSView(), close])
        row.spacing = 6
        row.edgeInsets = NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        height.constant = 0
        height.isActive = true
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    var isOpen: Bool { !isHidden }

    func show() {
        isHidden = false
        height.constant = 30
        window?.makeFirstResponder(field)
        field.selectText(nil)
    }

    func hide() {
        isHidden = true
        height.constant = 0
        message.stringValue = ""
        onClose?()
    }

    @objc private func closeClicked() { hide() }
    @objc private func nextClicked() { search(backwards: false) }
    @objc private func previousClicked() { search(backwards: true) }

    private func search(backwards: Bool) {
        let text = field.stringValue
        guard !text.isEmpty else {
            message.stringValue = ""
            return
        }
        onSearch?(text, backwards) { [weak self] found in
            self?.message.stringValue = found ? "" : L10n.t("find.none")
            self?.message.textColor = found ? .secondaryLabelColor : Theme.warning
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            search(backwards: NSApp.currentEvent?.modifierFlags.contains(.shift) == true)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            hide()
            return true
        default:
            return false
        }
    }
}

enum ViewerFind {
    /// Finds `needle` in a text view, from the selection on, and selects it.
    static func select(_ needle: String, in view: NSTextView, backwards: Bool) -> Bool {
        let text = view.string as NSString
        let selection = view.selectedRange()
        var range = NSRange(location: NSNotFound, length: 0)
        if backwards {
            range = text.range(of: needle, options: [.caseInsensitive, .backwards], range: NSRange(location: 0, length: selection.location))
            if range.location == NSNotFound { range = text.range(of: needle, options: [.caseInsensitive, .backwards]) }
        } else {
            let start = min(text.length, selection.location + selection.length)
            range = text.range(of: needle, options: .caseInsensitive, range: NSRange(location: start, length: text.length - start))
            if range.location == NSNotFound { range = text.range(of: needle, options: .caseInsensitive) }
        }
        guard range.location != NSNotFound else { return false }
        view.setSelectedRange(range)
        view.scrollRangeToVisible(range)
        view.showFindIndicator(for: range)
        return true
    }

    /// Finds `needle` on a web page and scrolls to it.
    static func find(_ needle: String, in web: WKWebView, backwards: Bool, done: @escaping (Bool) -> Void) {
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.wraps = true
        configuration.caseSensitive = false
        web.find(needle, configuration: configuration) { done($0.matchFound) }
    }

    /// Finds `needle` in a PDF, after the current match or at the page in view.
    static func find(_ needle: String, in pdf: PDFView, backwards: Bool) -> Bool {
        guard let document = pdf.document else { return false }
        let matches = document.findString(needle, withOptions: .caseInsensitive)
        guard !matches.isEmpty else {
            pdf.highlightedSelections = nil
            return false
        }
        pdf.highlightedSelections = matches
        for match in matches { match.color = NSColor.systemYellow.withAlphaComponent(0.5) }
        // The next match after the current one, in page order; the first or last when there is none.
        func position(_ selection: PDFSelection) -> (Int, CGFloat) {
            guard let page = selection.pages.first else { return (0, 0) }
            return (document.index(for: page), -selection.bounds(for: page).maxY)
        }
        let order = matches.sorted { position($0) < position($1) }
        var target = backwards ? order.last : order.first
        if let current = pdf.currentSelection.flatMap({ $0.pages.isEmpty ? nil : $0 }) {
            let here = position(current)
            let later = order.filter { backwards ? position($0) < here : position($0) > here }
            target = (backwards ? later.last : later.first) ?? target
        } else if let page = pdf.currentPage {
            let here = document.index(for: page)
            let later = order.filter { backwards ? position($0).0 < here : position($0).0 >= here }
            target = (backwards ? later.last : later.first) ?? target
        }
        guard let found = target else { return false }
        pdf.setCurrentSelection(found, animate: true)
        pdf.go(to: found)
        return true
    }
}
