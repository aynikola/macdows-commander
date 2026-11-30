import AppKit
import MacdowsCore
import UniformTypeIdentifiers

enum PhotoTool: Int, CaseIterable {
    case move, erase, paint, magic, rect, ellipse, lasso, crop, picker

    var key: String {
        ["v", "e", "b", "w", "m", "o", "l", "c", "i"][rawValue]
    }

    var title: String { L10n.t("magic.tool.\(self)") }
}

/// The picture and what is being done to it with the mouse. Points are in canvas pixels from the top left.
final class PhotoCanvasView: NSView {
    weak var owner: PhotoMagicController?
    var zoom: CGFloat = 1 { didSet { resize() } }
    var selection: CGPath? { didSet { needsDisplay = true } }
    var cropRect: CGRect? { didSet { needsDisplay = true } }
    private var stroke: [CGPoint] = []

    private enum Drag {
        case move(start: CGPoint, origin: CGPoint)
        case scale(anchor: CGPoint, distance: CGFloat, layer: PhotoLayer)
        case shape(start: CGPoint)
        case lasso
        case stroke
        case crop(anchor: CGPoint)
        case cropMove(dx: CGFloat, dy: CGFloat)
    }
    private var drag: Drag?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func resize() {
        guard let owner else { return }
        setFrameSize(NSSize(width: max(1, (CGFloat(owner.picture.width) * zoom).rounded()), height: max(1, (CGFloat(owner.picture.height) * zoom).rounded())))
        needsDisplay = true
    }

    private func point(_ event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        return CGPoint(x: local.x / zoom, y: local.y / zoom)
    }

    // MARK: Drawing

    /// Draws an image upright in this flipped view.
    private func draw(_ image: CGImage, in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: CGRect(origin: .zero, size: rect.size))
        context.restoreGState()
    }

    private static let checkerboard = NSColor(patternImage: NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
        NSColor(white: 0.55, alpha: 1).setFill()
        rect.fill()
        NSColor(white: 0.75, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 8, height: 8).fill()
        NSRect(x: 8, y: 8, width: 8, height: 8).fill()
        return true
    })

    override func draw(_ dirtyRect: NSRect) {
        guard let owner, let context = NSGraphicsContext.current?.cgContext else { return }
        let picture = owner.picture
        let canvas = CGRect(x: 0, y: 0, width: picture.width, height: picture.height)
        Self.checkerboard.setFill()
        bounds.fill()
        context.saveGState()
        context.scaleBy(x: zoom, y: zoom)
        context.clip(to: canvas)
        context.interpolationQuality = zoom > 2 ? .none : .default
        for (index, layer) in picture.layers.enumerated() where layer.isVisible {
            context.saveGState()
            context.setAlpha(layer.opacity)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            draw(layer.image, in: layer.frame, context: context)
            // The stroke being made shows on its layer before it becomes part of it.
            if index == owner.selected, !stroke.isEmpty {
                if owner.tool == .erase { context.setBlendMode(.clear) }
                context.setStrokeColor(owner.tool == .erase ? CGColor(gray: 0, alpha: 1) : owner.currentColor)
                context.setLineWidth(owner.brushRadius * 2)
                context.setLineCap(.round)
                context.setLineJoin(.round)
                context.move(to: stroke[0])
                for point in stroke.count > 1 ? Array(stroke.dropFirst()) : [stroke[0]] { context.addLine(to: point) }
                context.strokePath()
            }
            context.endTransparencyLayer()
            context.restoreGState()
        }
        context.restoreGState()

        context.saveGState()
        context.scaleBy(x: zoom, y: zoom)
        let hair = 1 / zoom
        context.setLineWidth(hair)
        if let selection {
            for (color, phase) in [(CGColor(gray: 1, alpha: 1), CGFloat(0)), (CGColor(gray: 0, alpha: 1), 4 * hair)] {
                context.setStrokeColor(color)
                context.setLineDash(phase: phase, lengths: [4 * hair, 4 * hair])
                context.addPath(selection)
                context.strokePath()
            }
        }
        context.setLineDash(phase: 0, lengths: [])
        if owner.tool == .move, let layer = owner.selectedLayer, layer.isVisible {
            context.setStrokeColor(NSColor.controlAccentColor.cgColor)
            context.setLineWidth(1.5 * hair)
            context.stroke(layer.frame)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            for corner in corners(layer.frame) {
                let box = CGRect(x: corner.x - 5 * hair, y: corner.y - 5 * hair, width: 10 * hair, height: 10 * hair)
                context.fill(box)
                context.stroke(box)
            }
        }
        if let cropRect {
            context.setFillColor(CGColor(gray: 0, alpha: 0.55))
            context.addRect(canvas)
            context.addRect(cropRect)
            context.fillPath(using: .evenOdd)
            context.setStrokeColor(CGColor(gray: 1, alpha: 1))
            context.stroke(cropRect)
            for third in 1...2 {
                let x = cropRect.minX + cropRect.width * CGFloat(third) / 3, y = cropRect.minY + cropRect.height * CGFloat(third) / 3
                context.setStrokeColor(CGColor(gray: 1, alpha: 0.35))
                context.strokeLineSegments(between: [CGPoint(x: x, y: cropRect.minY), CGPoint(x: x, y: cropRect.maxY), CGPoint(x: cropRect.minX, y: y), CGPoint(x: cropRect.maxX, y: y)])
            }
        }
        context.restoreGState()
    }

    private func corners(_ rect: CGRect) -> [CGPoint] {
        [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)]
    }

    // MARK: Mouse

    private func clamped(_ point: CGPoint) -> CGPoint {
        guard let owner else { return point }
        return CGPoint(x: max(0, min(CGFloat(owner.picture.width), point.x)), y: max(0, min(CGFloat(owner.picture.height), point.y)))
    }

    private func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// A crop corner dragged from `anchor`, kept to the chosen shape.
    private func cropped(from anchor: CGPoint, to point: CGPoint) -> CGRect {
        var end = clamped(point)
        if let ratio = owner?.cropRatio {
            let dx = end.x - anchor.x, dy = end.y - anchor.y
            var width = abs(dx), height = width / ratio
            if height > abs(dy) {
                height = abs(dy)
                width = height * ratio
            }
            end = CGPoint(x: anchor.x + (dx < 0 ? -width : width), y: anchor.y + (dy < 0 ? -height : height))
        }
        return rect(anchor, end)
    }

    override func mouseDown(with event: NSEvent) {
        guard let owner else { return }
        window?.makeFirstResponder(self)
        press(at: point(event), reach: 8 / zoom, owner: owner)
    }

    override func mouseDragged(with event: NSEvent) { drag(to: point(event)) }
    override func mouseUp(with event: NSEvent) { release() }

    /// Also used by the tests, which have no mouse.
    func press(at point: CGPoint, reach: CGFloat, owner: PhotoMagicController) {
        switch owner.tool {
        case .move:
            if let layer = owner.selectedLayer, let corner = corners(layer.frame).firstIndex(where: { abs($0.x - point.x) <= reach && abs($0.y - point.y) <= reach }) {
                let anchor = corners(layer.frame)[3 - corner]
                drag = .scale(anchor: anchor, distance: max(1, hypot(point.x - anchor.x, point.y - anchor.y)), layer: layer)
                owner.remember()
                return
            }
            if let hit = owner.picture.layer(at: point) { owner.selected = hit }
            if let layer = owner.selectedLayer, layer.frame.contains(point) {
                owner.remember()
                drag = .move(start: point, origin: layer.origin)
            }
        case .erase, .paint:
            guard owner.selectedLayer != nil else { return }
            stroke = [point]
            drag = .stroke
        case .magic: owner.magicErase(at: point)
        case .picker: owner.pickColor(at: point)
        case .rect, .ellipse:
            selection = nil
            drag = .shape(start: clamped(point))
        case .lasso:
            stroke = []
            let path = CGMutablePath()
            path.move(to: clamped(point))
            selection = path
            drag = .lasso
        case .crop:
            if let cropRect, let corner = corners(cropRect).firstIndex(where: { abs($0.x - point.x) <= reach && abs($0.y - point.y) <= reach }) {
                drag = .crop(anchor: corners(cropRect)[3 - corner])
            } else if let cropRect, cropRect.contains(point) {
                drag = .cropMove(dx: point.x - cropRect.minX, dy: point.y - cropRect.minY)
            } else {
                drag = .crop(anchor: clamped(point))
            }
        }
        needsDisplay = true
    }

    func drag(to point: CGPoint) {
        guard let owner else { return }
        switch drag {
        case .move(let start, let origin):
            owner.moveSelected(to: CGPoint(x: (origin.x + point.x - start.x).rounded(), y: (origin.y + point.y - start.y).rounded()))
        case .scale(let anchor, let distance, let layer):
            owner.scaleSelected(layer, by: max(0.02, hypot(point.x - anchor.x, point.y - anchor.y) / distance), around: anchor)
        case .shape(let start):
            let area = rect(start, clamped(point))
            selection = owner.tool == .ellipse ? CGPath(ellipseIn: area, transform: nil) : CGPath(rect: area, transform: nil)
        case .lasso:
            if let path = selection?.mutableCopy() {
                path.addLine(to: clamped(point))
                selection = path
            }
        case .stroke: stroke.append(point)
        case .crop(let anchor): cropRect = cropped(from: anchor, to: point)
        case .cropMove(let dx, let dy):
            guard var area = cropRect else { return }
            area.origin.x = max(0, min(CGFloat(owner.picture.width) - area.width, point.x - dx))
            area.origin.y = max(0, min(CGFloat(owner.picture.height) - area.height, point.y - dy))
            cropRect = area
        case nil: return
        }
        needsDisplay = true
    }

    func release() {
        guard let owner else { return }
        switch drag {
        case .stroke:
            let points = stroke
            stroke = []
            owner.apply(stroke: points)
        case .lasso:
            if let path = selection?.mutableCopy() {
                path.closeSubpath()
                selection = path.boundingBox.width >= 2 && path.boundingBox.height >= 2 ? path : nil
            }
        case .shape:
            if let box = selection?.boundingBox, box.width < 2 || box.height < 2 { selection = nil }
        default: break
        }
        drag = nil
        owner.refresh()
    }
}

/// Macdows Photo Magic: a small layered picture editor, opened from the picture viewer.
final class PhotoMagicController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate, DocumentWindow {
    private static var open: [PhotoMagicController] = []

    static func open(image: CGImage, name: String, folder: String?) -> PhotoMagicController {
        let controller = PhotoMagicController(image: image, name: name, folder: folder)
        open.append(controller)
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        controller.zoomToFit()
        return controller
    }

    private(set) var picture: PhotoDocument
    private var undoSteps: [PhotoDocument] = []
    private var redoSteps: [PhotoDocument] = []
    private(set) var isDirty = false
    private let name: String
    private let folder: String?
    var onSaved: (() -> Void)?

    var tool = PhotoTool.move { didSet { toolChanged() } }
    /// The layer that tools work on, counted from the bottom.
    var selected = 0 { didSet { if selected != oldValue { refresh() } } }
    var selectedLayer: PhotoLayer? { picture.layers.indices.contains(selected) ? picture.layers[selected] : nil }

    let canvas = PhotoCanvasView()
    private let scroll = NSScrollView()
    private let tools = NSSegmentedControl()
    private let brushSize = NSSlider(value: 30, minValue: 1, maxValue: 300, target: nil, action: nil)
    private let tolerance = NSSlider(value: 40, minValue: 0, maxValue: 160, target: nil, action: nil)
    private let color = NSColorWell(frame: NSRect(x: 0, y: 0, width: 40, height: 22))
    private let ratios: [(String, CGFloat?)] = [("magic.free", nil), ("1:1", 1), ("4:3", 4.0 / 3), ("3:4", 3.0 / 4), ("3:2", 1.5), ("2:3", 2.0 / 3), ("16:9", 16.0 / 9), ("9:16", 9.0 / 16)]
    private let ratioPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let brushGroup = NSStackView()
    private let colorGroup = NSStackView()
    private let toleranceGroup = NSStackView()
    private let selectionGroup = NSStackView()
    private let cropGroup = NSStackView()
    private let status = NSTextField(labelWithString: "")
    private let table = NSTableView()
    private let opacity = NSSlider(value: 100, minValue: 0, maxValue: 100, target: nil, action: nil)

    private let textPanel = NSStackView()
    private let textField = NSTextField(string: "")
    private let textFont = NSPopUpButton(frame: .zero, pullsDown: false)
    private let textSize = NSTextField(string: "64")
    private let textBold = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let textColor = NSColorWell(frame: NSRect(x: 0, y: 0, width: 40, height: 22))
    private let outline = NSTextField(string: "0")
    private let outlineColor = NSColorWell(frame: NSRect(x: 0, y: 0, width: 40, height: 22))
    private let shadow = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let shadowColor = NSColorWell(frame: NSRect(x: 0, y: 0, width: 40, height: 22))
    private let shadowBlur = NSTextField(string: "8")
    private let shadowOffset = NSTextField(string: "4")
    private var isFilling = false
    /// Typing in one field is one undo step, not one per letter.
    private var textUndoTaken = false

    var brushRadius: CGFloat { CGFloat(brushSize.doubleValue) / 2 }
    var cropRatio: CGFloat? { ratios[max(0, ratioPopup.indexOfSelectedItem)].1 }
    var currentColor: CGColor { ImageEditUI.cgColor(color) }

    init(image: CGImage, name: String, folder: String?) {
        picture = PhotoDocument(image: image, name: (name as NSString).deletingPathExtension)
        self.name = name
        self.folder = folder
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1400, height: 900)
        let window = KeyFirstWindow(contentRect: NSRect(x: 0, y: 0, width: min(1200, screen.width), height: min(780, screen.height)), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Macdows Photo Magic — \(name)"
        window.appearance = NSAppearance(named: .darkAqua)
        window.center()
        super.init(window: window)
        window.delegate = self
        window.onKey = { [weak self] in self?.handleKey($0) ?? false }
        build(in: window)
        OpenDocuments.add(self)
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    // MARK: Layout

    private func button(_ title: String, tip: String? = nil, _ selector: Selector) -> NSButton {
        ImageEditUI.button(title, tip: tip, self, selector)
    }

    private func row(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        stack.translatesAutoresizingMaskIntoConstraints = false
        return stack
    }

    private func build(in window: NSWindow) {
        guard let content = window.contentView else { return }
        tools.segmentCount = PhotoTool.allCases.count
        for tool in PhotoTool.allCases {
            tools.setLabel(tool.title, forSegment: tool.rawValue)
            tools.setToolTip("\(tool.title) (\(tool.key.uppercased()))", forSegment: tool.rawValue)
        }
        tools.trackingMode = .selectOne
        tools.selectedSegment = 0
        tools.controlSize = .small
        tools.font = AppFont.interface(11)
        tools.refusesFirstResponder = true
        tools.target = self
        tools.action = #selector(toolClicked)

        let actions = row([
            button(L10n.t("magic.cutout"), tip: L10n.t("magic.cutoutTip"), #selector(cutOutClicked)),
            button(L10n.t("image.resize"), #selector(resizeClicked)),
            button("↶", tip: "⌘Z", #selector(undoClicked)), button("↷", tip: "⌘⇧Z", #selector(redoClicked)),
            button("−", #selector(zoomOutClicked)), button("+", #selector(zoomInClicked)), button(L10n.t("magic.fit"), #selector(zoomToFit)),
            NSView(),
            button("🖨", tip: L10n.t("print.button") + " ⌘P", #selector(printCurrent(_:))),
            button(L10n.t("magic.export"), tip: "⌘S", #selector(exportClicked)),
        ])
        let toolRow = row([tools, NSView()])

        brushSize.widthAnchor.constraint(equalToConstant: 140).isActive = true
        tolerance.widthAnchor.constraint(equalToConstant: 140).isActive = true
        color.color = .systemRed
        color.widthAnchor.constraint(equalToConstant: 40).isActive = true
        ratios.forEach { ratioPopup.addItem(withTitle: $0.0.hasPrefix("magic.") ? L10n.t($0.0) : $0.0) }
        ratioPopup.controlSize = .small
        ratioPopup.refusesFirstResponder = true
        ratioPopup.target = self
        ratioPopup.action = #selector(ratioChanged)
        brushGroup.addArrangedSubview(ImageEditUI.labeled(L10n.t("magic.brush"), brushSize))
        colorGroup.addArrangedSubview(ImageEditUI.labeled(L10n.t("magic.color"), color))
        toleranceGroup.addArrangedSubview(ImageEditUI.labeled(L10n.t("magic.tolerance"), tolerance))
        [button(L10n.t("magic.delete"), tip: "⌫", #selector(deleteSelection)), button(L10n.t("magic.keep"), #selector(keepSelection)),
         button(L10n.t("magic.copy"), #selector(copySelection)), button(L10n.t("magic.deselect"), #selector(deselect))].forEach { selectionGroup.addArrangedSubview($0) }
        [ImageEditUI.labeled(L10n.t("magic.ratio"), ratioPopup), button(L10n.t("image.apply"), tip: "↩", #selector(applyCrop)), button(L10n.t("image.cancel"), #selector(deselect))].forEach { cropGroup.addArrangedSubview($0) }
        status.font = AppFont.interface(11)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        let options = row([brushGroup, colorGroup, toleranceGroup, selectionGroup, cropGroup, status, NSView()])
        options.heightAnchor.constraint(equalToConstant: 32).isActive = true

        let clip = CenteringClip()
        clip.drawsBackground = false
        scroll.contentView = clip
        scroll.documentView = canvas
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = NSColor(white: 0.12, alpha: 1)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        canvas.owner = self

        let side = buildSide()
        for view in [actions, toolRow, options, scroll, side] as [NSView] { content.addSubview(view) }
        NSLayoutConstraint.activate([
            actions.topAnchor.constraint(equalTo: content.topAnchor),
            actions.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            actions.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            toolRow.topAnchor.constraint(equalTo: actions.bottomAnchor),
            toolRow.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            toolRow.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            options.topAnchor.constraint(equalTo: toolRow.bottomAnchor),
            options.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            options.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: options.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            scroll.trailingAnchor.constraint(equalTo: side.leadingAnchor),
            side.topAnchor.constraint(equalTo: options.bottomAnchor),
            side.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            side.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            side.widthAnchor.constraint(equalToConstant: 240),
        ])
        toolChanged()
    }

    private func buildSide() -> NSView {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("layer"))
        column.width = 200
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 30
        table.dataSource = self
        table.delegate = self
        table.refusesFirstResponder = true
        let list = NSScrollView()
        list.documentView = table
        list.hasVerticalScroller = true
        list.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true

        let layerButtons = NSStackView(views: [
            button(L10n.t("magic.addImage"), #selector(addImageClicked)), button(L10n.t("magic.addText"), #selector(addTextClicked)),
        ])
        let orderButtons = NSStackView(views: [
            button("▲", tip: L10n.t("magic.up"), #selector(layerUp)), button("▼", tip: L10n.t("magic.down"), #selector(layerDown)),
            button("⧉", tip: L10n.t("magic.duplicate"), #selector(duplicateLayer)), button("🗑", tip: L10n.t("magic.removeLayer"), #selector(removeLayer)),
        ])
        opacity.target = self
        opacity.action = #selector(opacityChanged)

        textFont.addItems(withTitles: NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") })
        textFont.selectItem(withTitle: "Helvetica")
        textFont.widthAnchor.constraint(equalToConstant: 200).isActive = true
        textBold.title = L10n.t("image.bold")
        shadow.title = L10n.t("image.shadow")
        textColor.color = .white
        outlineColor.color = .black
        shadowColor.color = .black
        for well in [textColor, outlineColor, shadowColor] { well.widthAnchor.constraint(equalToConstant: 40).isActive = true }
        for field in [textSize, outline, shadowBlur, shadowOffset] {
            field.delegate = self
            field.controlSize = .small
            field.widthAnchor.constraint(equalToConstant: 46).isActive = true
        }
        textField.delegate = self
        textField.placeholderString = L10n.t("image.textHint")
        textField.widthAnchor.constraint(equalToConstant: 216).isActive = true
        for control in [textFont, textBold, textColor, outlineColor, shadow, shadowColor] as [NSControl] {
            control.target = self
            control.action = #selector(textStyleChanged)
        }
        [textField, textFont,
         NSStackView(views: [ImageEditUI.labeled(L10n.t("image.size"), textSize), textBold, textColor]),
         NSStackView(views: [ImageEditUI.labeled(L10n.t("magic.outline"), outline), outlineColor]),
         NSStackView(views: [shadow, shadowColor]),
         NSStackView(views: [ImageEditUI.labeled(L10n.t("image.blur"), shadowBlur), ImageEditUI.labeled(L10n.t("magic.offset"), shadowOffset)])].forEach { textPanel.addArrangedSubview($0) }
        textPanel.orientation = .vertical
        textPanel.alignment = .leading
        textPanel.spacing = 6

        let title = NSTextField(labelWithString: L10n.t("magic.layers"))
        title.font = AppFont.interface(12, bold: true)
        let side = NSStackView(views: [title, list, layerButtons, orderButtons, ImageEditUI.labeled(L10n.t("magic.opacity"), opacity), textPanel])
        side.orientation = .vertical
        side.alignment = .leading
        side.spacing = 8
        side.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 10, right: 10)
        side.translatesAutoresizingMaskIntoConstraints = false
        list.widthAnchor.constraint(equalToConstant: 220).isActive = true
        opacity.widthAnchor.constraint(equalToConstant: 150).isActive = true
        return side
    }

    // MARK: State

    func numberOfRows(in tableView: NSTableView) -> Int { picture.layers.count }

    /// The top layer is the first row.
    private func layerIndex(row: Int) -> Int { picture.layers.count - 1 - row }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let layer = picture.layers[layerIndex(row: row)]
        let eye = NSButton(checkboxWithTitle: "", target: self, action: #selector(visibilityClicked(_:)))
        eye.state = layer.isVisible ? .on : .off
        eye.tag = layerIndex(row: row)
        let picture = NSImageView(image: NSImage(cgImage: layer.image, size: NSSize(width: layer.image.width, height: layer.image.height)))
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.widthAnchor.constraint(equalToConstant: 36).isActive = true
        picture.heightAnchor.constraint(equalToConstant: 26).isActive = true
        let label = NSTextField(labelWithString: (layer.text != nil ? "T  " : "") + layer.name)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        let stack = NSStackView(views: [eye, picture, label])
        stack.spacing = 6
        return stack
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isFilling, table.selectedRow >= 0 else { return }
        selected = layerIndex(row: table.selectedRow)
    }

    func refresh() {
        guard !isFilling else { return }
        isFilling = true
        defer { isFilling = false }
        if !picture.layers.indices.contains(selected) { selected = max(0, picture.layers.count - 1) }
        table.reloadData()
        if !picture.layers.isEmpty { table.selectRowIndexes([picture.layers.count - 1 - selected], byExtendingSelection: false) }
        opacity.doubleValue = Double(selectedLayer?.opacity ?? 1) * 100
        let block = selectedLayer?.text
        textPanel.isHidden = block == nil
        if let block, textField.currentEditor() == nil {
            textField.stringValue = block.text
            textSize.stringValue = String(Int(block.fontSize))
            textColor.color = NSColor(cgColor: block.color) ?? .white
            outline.stringValue = String(Int(block.outlineWidth))
            outlineColor.color = NSColor(cgColor: block.outlineColor) ?? .black
            shadow.state = block.hasShadow ? .on : .off
            shadowColor.color = NSColor(cgColor: block.shadowColor) ?? .black
            shadowBlur.stringValue = String(Int(block.shadowBlur))
            shadowOffset.stringValue = String(Int(block.shadowX))
            if let font = NSFont(name: block.fontName, size: 12) {
                if let family = font.familyName { textFont.selectItem(withTitle: family) }
                textBold.state = NSFontManager.shared.traits(of: font).contains(.boldFontMask) ? .on : .off
            }
        }
        window?.isDocumentEdited = isDirty
        status.stringValue = "\(picture.width)×\(picture.height) — \(Int((canvas.zoom * 100).rounded()))%"
        canvas.resize()
    }

    private func toolChanged() {
        tools.selectedSegment = tool.rawValue
        brushGroup.isHidden = !(tool == .erase || tool == .paint)
        colorGroup.isHidden = !(tool == .paint || tool == .picker)
        toleranceGroup.isHidden = tool != .magic
        selectionGroup.isHidden = !(tool == .rect || tool == .ellipse || tool == .lasso)
        cropGroup.isHidden = tool != .crop
        if tool == .crop {
            canvas.selection = nil
            ratioChanged()
        } else {
            canvas.cropRect = nil
            if selectionGroup.isHidden { canvas.selection = nil }
        }
        canvas.needsDisplay = true
    }

    @objc private func toolClicked() { tool = PhotoTool(rawValue: tools.selectedSegment) ?? .move }

    @objc private func ratioChanged() {
        guard tool == .crop else { return }
        if let ratio = cropRatio {
            canvas.cropRect = picture.centered(ratio: ratio)
        } else {
            canvas.cropRect = CGRect(x: 0, y: 0, width: picture.width, height: picture.height).insetBy(dx: CGFloat(picture.width) / 10, dy: CGFloat(picture.height) / 10)
        }
    }

    // MARK: Changing

    /// Keeps the picture as it is now as an undo step.
    func remember() {
        undoSteps.append(picture)
        if undoSteps.count > 30 { undoSteps.removeFirst() }
        redoSteps = []
        isDirty = true
        textUndoTaken = false
    }

    private func change(_ body: (inout PhotoDocument) -> Void) {
        remember()
        body(&picture)
        refresh()
    }

    @objc func undoClicked() {
        guard let previous = undoSteps.popLast() else { return }
        redoSteps.append(picture)
        picture = previous
        isDirty = !undoSteps.isEmpty
        textUndoTaken = false
        canvas.selection = nil
        refresh()
    }

    @objc func redoClicked() {
        guard let next = redoSteps.popLast() else { return }
        undoSteps.append(picture)
        picture = next
        isDirty = true
        textUndoTaken = false
        refresh()
    }

    func moveSelected(to origin: CGPoint) {
        guard let layer = selectedLayer else { return }
        picture.layers[selected].text?.x += origin.x - layer.origin.x
        picture.layers[selected].text?.y += origin.y - layer.origin.y
        picture.layers[selected].origin = origin
        canvas.needsDisplay = true
    }

    func scaleSelected(_ start: PhotoLayer, by factor: CGFloat, around anchor: CGPoint) {
        guard picture.layers.indices.contains(selected) else { return }
        picture.layers[selected].scaleX = start.scaleX * factor
        picture.layers[selected].scaleY = start.scaleY * factor
        picture.layers[selected].origin = CGPoint(x: anchor.x + (start.origin.x - anchor.x) * factor, y: anchor.y + (start.origin.y - anchor.y) * factor)
        canvas.needsDisplay = true
    }

    func apply(stroke points: [CGPoint]) {
        let color = tool == .paint ? currentColor : nil
        change { $0.stroke(points, radius: brushRadius, color: color, layer: selected) }
    }

    func magicErase(at point: CGPoint) {
        if let hit = picture.layer(at: point) { selected = hit }
        change { $0.magicErase(at: point, tolerance: Int(tolerance.doubleValue), layer: selected) }
    }

    func pickColor(at point: CGPoint) {
        guard let found = picture.color(at: point), let picked = NSColor(cgColor: found)?.usingColorSpace(.sRGB) else { return }
        color.color = picked
        textColor.color = picked
        let hex = String(format: "#%02X%02X%02X", Int((picked.redComponent * 255).rounded()), Int((picked.greenComponent * 255).rounded()), Int((picked.blueComponent * 255).rounded()))
        status.stringValue = L10n.t("magic.picked", hex)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(hex, forType: .string)
    }

    @objc func deleteSelection() {
        guard let selection = canvas.selection else { return NSSound.beep() }
        change { $0.erase(selection, inside: true, layer: selected) }
    }

    @objc func keepSelection() {
        guard let selection = canvas.selection else { return NSSound.beep() }
        change { $0.erase(selection, inside: false, layer: selected) }
    }

    @objc func copySelection() {
        guard let selection = canvas.selection else { return NSSound.beep() }
        change { $0.copySelection(selection, layer: selected) }
        selected = min(picture.layers.count - 1, selected + 1)
        canvas.selection = nil
        tool = .move
        refresh()
    }

    @objc func deselect() {
        canvas.selection = nil
        canvas.cropRect = nil
        if tool == .crop { tool = .move }
    }

    @objc func applyCrop() {
        guard let area = canvas.cropRect, area.width >= 1, area.height >= 1 else { return NSSound.beep() }
        change { $0.crop(to: area) }
        tool = .move
        zoomToFit()
    }

    @objc func cutOutClicked() {
        guard let layer = selectedLayer else { return }
        status.stringValue = L10n.t("magic.working")
        let id = layer.id, image = layer.image
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try PhotoDocument.subject(of: image) }
            DispatchQueue.main.async {
                guard let self, let index = self.picture.layers.firstIndex(where: { $0.id == id }) else { return }
                switch result {
                case .success(let cut):
                    self.change {
                        $0.layers[index].image = cut
                        $0.layers[index].text = nil
                    }
                case .failure(let error):
                    self.refresh()
                    let key = (error as? PhotoError) == .unavailable ? "magic.cutoutOld" : "magic.noSubject"
                    self.status.stringValue = L10n.t(key)
                    NSSound.beep()
                }
            }
        }
    }

    @objc func resizeClicked() {
        guard let window else { return }
        let fields = ResizeFields(width: picture.width, height: picture.height)
        let alert = NSAlert()
        alert.messageText = L10n.t("image.resize")
        alert.accessoryView = ImageEditUI.form([
            ImageEditUI.labeled(L10n.t("magic.widthLabel"), fields.widthField), ImageEditUI.labeled(L10n.t("magic.heightLabel"), fields.heightField), fields.lock,
        ])
        for field in [fields.widthField, fields.heightField] { field.widthAnchor.constraint(equalToConstant: 80).isActive = true }
        alert.addButton(withTitle: L10n.t("common.ok"))
        alert.addButton(withTitle: L10n.t("common.cancel"))
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self, let width = Int(fields.widthField.stringValue), let height = Int(fields.heightField.stringValue) else { return }
            self.resizePicture(width: width, height: height)
        }
    }

    func resizePicture(width: Int, height: Int) {
        change { $0.resize(width: width, height: height) }
        zoomToFit()
    }

    // MARK: Layers

    func add(_ image: CGImage, name: String) {
        let layer = picture.placed(image, name: name)
        change { $0.layers.append(layer) }
        selected = picture.layers.count - 1
        tool = .move
        refresh()
    }

    @objc private func addImageClicked() {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        if let folder { panel.directoryURL = URL(fileURLWithPath: folder, isDirectory: true) }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK else { return }
            for url in panel.urls {
                guard let image = ImageOps.load(url) else { continue }
                self?.add(image, name: url.deletingPathExtension().lastPathComponent)
            }
        }
    }

    @objc func addTextClicked() {
        let size = max(12, (CGFloat(min(picture.width, picture.height)) / 10).rounded())
        var block = TextBlock(text: L10n.t("magic.sampleText"), fontName: "Helvetica", fontSize: size, color: ImageEditUI.cgColor(textColor),
                              x: (CGFloat(picture.width) * 0.1).rounded(), y: (CGFloat(picture.height) * 0.4).rounded())
        block.shadowBlur = (size / 8).rounded()
        block.shadowX = (size / 20).rounded()
        block.shadowY = block.shadowX
        guard let layer = PhotoDocument.textLayer(block) else { return }
        window?.makeFirstResponder(nil)
        change { $0.layers.append(layer) }
        selected = picture.layers.count - 1
        tool = .move
        refresh()
        window?.makeFirstResponder(textField)
    }

    @objc private func textStyleChanged() { updateText() }

    func controlTextDidChange(_ notification: Notification) { updateText() }

    func controlTextDidEndEditing(_ notification: Notification) { textUndoTaken = false }

    func updateText() {
        guard !isFilling, var block = selectedLayer?.text else { return }
        block.text = textField.stringValue
        block.fontSize = max(4, min(2000, CGFloat(Double(textSize.stringValue) ?? Double(block.fontSize))))
        let family = textFont.titleOfSelectedItem ?? "Helvetica"
        let traits: NSFontTraitMask = textBold.state == .on ? .boldFontMask : []
        block.fontName = NSFontManager.shared.font(withFamily: family, traits: traits, weight: 5, size: 12)?.fontName ?? family
        block.color = ImageEditUI.cgColor(textColor)
        block.outlineWidth = max(0, min(100, CGFloat(Double(outline.stringValue) ?? 0)))
        block.outlineColor = ImageEditUI.cgColor(outlineColor)
        block.hasShadow = shadow.state == .on
        block.shadowColor = ImageEditUI.cgColor(shadowColor)
        block.shadowBlur = CGFloat(Double(shadowBlur.stringValue) ?? 0)
        block.shadowX = CGFloat(Double(shadowOffset.stringValue) ?? 0)
        block.shadowY = block.shadowX
        if !textUndoTaken {
            remember()
            textUndoTaken = true
        }
        picture.setText(block, layer: selected)
        refresh()
    }

    @objc private func visibilityClicked(_ sender: NSButton) {
        guard picture.layers.indices.contains(sender.tag) else { return }
        change { $0.layers[sender.tag].isVisible = sender.state == .on }
    }

    @objc private func opacityChanged() {
        guard picture.layers.indices.contains(selected) else { return }
        if NSApp.currentEvent?.type == .leftMouseDown { remember() }
        picture.layers[selected].opacity = CGFloat(opacity.doubleValue / 100)
        isDirty = true
        canvas.needsDisplay = true
    }

    @objc func layerUp() { swapLayer(with: selected + 1) }
    @objc func layerDown() { swapLayer(with: selected - 1) }

    private func swapLayer(with other: Int) {
        guard picture.layers.indices.contains(other), picture.layers.indices.contains(selected) else { return }
        let from = selected
        change { $0.layers.swapAt(from, other) }
        selected = other
    }

    @objc func duplicateLayer() {
        guard let layer = selectedLayer else { return }
        let all = CGPath(rect: layer.frame.insetBy(dx: -1, dy: -1), transform: nil)
        change { $0.copySelection(all, layer: selected) }
        selected += 1
    }

    @objc func removeLayer() {
        guard picture.layers.count > 1, picture.layers.indices.contains(selected) else { return NSSound.beep() }
        let index = selected
        change { $0.layers.remove(at: index) }
    }

    // MARK: Zoom

    private func setZoom(_ value: CGFloat) {
        canvas.zoom = max(0.02, min(16, value))
        refresh()
    }

    @objc func zoomInClicked() { setZoom(canvas.zoom * 1.25) }
    @objc func zoomOutClicked() { setZoom(canvas.zoom / 1.25) }

    @objc func zoomToFit() {
        window?.contentView?.layoutSubtreeIfNeeded()
        let room = scroll.contentSize
        guard room.width > 0, room.height > 0 else { return }
        setZoom(min(1, min((room.width - 20) / CGFloat(picture.width), (room.height - 20) / CGFloat(picture.height))))
    }

    // MARK: Saving

    func write(to url: URL, format: ImageFormat, quality: CGFloat) throws {
        guard let image = picture.composite(), let data = ImageOps.encode(image, as: format, quality: quality) else { throw PhotoError.tooLarge }
        try data.write(to: url, options: .atomic)
        isDirty = false
        window?.isDocumentEdited = false
        onSaved?()
    }

    @objc func exportClicked() {
        guard let window else { return }
        let formats: [(ImageFormat, String)] = [(.png, "PNG"), (.jpeg, "JPG"), (.webp, "WebP"), (.gif, "GIF")]
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        formats.forEach { popup.addItem(withTitle: $0.1) }
        let stem = (name as NSString).deletingPathExtension
        let panel = NSSavePanel()
        panel.nameFieldStringValue = stem + " magic.png"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        if let folder { panel.directoryURL = URL(fileURLWithPath: folder, isDirectory: true) }
        let changer = BlockTarget { [weak popup, weak panel] in
            guard let popup, let panel else { return }
            panel.nameFieldStringValue = (panel.nameFieldStringValue as NSString).deletingPathExtension + "." + formats[popup.indexOfSelectedItem].0.fileExtension
        }
        popup.target = changer
        popup.action = #selector(BlockTarget.fire)
        let box = NSStackView(views: [ImageEditUI.labeled(L10n.t("image.format"), popup)])
        box.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        box.frame = NSRect(origin: .zero, size: box.fittingSize)
        panel.accessoryView = box
        panel.beginSheetModal(for: window) { [weak self] response in
            withExtendedLifetime(changer) {}
            guard response == .OK, let url = panel.url, let self else { return }
            do {
                try self.write(to: url, format: formats[popup.indexOfSelectedItem].0, quality: 0.92)
                self.status.stringValue = L10n.t("export.done", url.lastPathComponent)
            } catch {
                self.status.stringValue = L10n.t("image.saveFailed", url.lastPathComponent)
                NSSound.beep()
            }
        }
    }

    @objc func printCurrent(_ sender: Any?) {
        guard let image = picture.composite() else { return }
        Printing.image(NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)), title: name, window: window)
    }

    // MARK: Keys

    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option])
        let letter = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command {
            switch letter {
            case "s": exportClicked()
            case "p": printCurrent(nil)
            case "z" where !(window?.firstResponder is NSText): event.modifierFlags.contains(.shift) ? redoClicked() : undoClicked()
            default: return false
            }
            return true
        }
        // Typing in a field stays typing.
        guard flags.isEmpty, !(window?.firstResponder is NSText) else { return false }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 36, 76 where tool == .crop: applyCrop()
        case 53:
            if canvas.selection != nil || canvas.cropRect != nil { deselect() } else { window?.performClose(nil) }
        case 51, 117: deleteSelection()
        case 123, 124, 125, 126:
            guard tool == .move, let layer = selectedLayer else { return false }
            remember()
            let dx: CGFloat = event.keyCode == 123 ? -step : event.keyCode == 124 ? step : 0
            let dy: CGFloat = event.keyCode == 126 ? -step : event.keyCode == 125 ? step : 0
            moveSelected(to: CGPoint(x: layer.origin.x + dx, y: layer.origin.y + dy))
        default:
            if let found = PhotoTool.allCases.first(where: { $0.key == letter }) {
                tool = found
            } else if letter == "[" || letter == "]" {
                brushSize.doubleValue *= letter == "]" ? 1.25 : 0.8
            } else if letter == "+" || letter == "=" {
                zoomInClicked()
            } else if letter == "-" {
                zoomOutClicked()
            } else if letter == "0" {
                zoomToFit()
            } else {
                return false
            }
        }
        return true
    }

    // MARK: Closing

    func markClean() { isDirty = false }

    func askToDiscard(_ answer: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = L10n.t("image.unsavedTitle", name)
        alert.informativeText = L10n.t("image.unsavedText")
        alert.addButton(withTitle: L10n.t("image.discard"))
        alert.addButton(withTitle: L10n.t("common.cancel"))
        alert.buttons[0].hasDestructiveAction = true
        guard let window else { return answer(alert.runModal() == .alertFirstButtonReturn) }
        window.makeKeyAndOrderFront(nil)
        alert.beginSheetModal(for: window) { answer($0 == .alertFirstButtonReturn) }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard isDirty else { return true }
        askToDiscard { [weak self] fine in
            guard fine, let self else { return }
            self.markClean()
            self.window?.close()
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        OpenDocuments.remove(self)
        Self.open.removeAll { $0 === self }
    }
}

/// Keeps a smaller-than-window picture in the middle.
private final class CenteringClip: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let document = documentView else { return rect }
        if document.frame.width < proposedBounds.width { rect.origin.x = (document.frame.width - proposedBounds.width) / 2 }
        if document.frame.height < proposedBounds.height { rect.origin.y = (document.frame.height - proposedBounds.height) / 2 }
        return rect
    }
}
