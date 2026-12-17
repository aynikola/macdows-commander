import AppKit

/// One picture in the grid: the picture, with its name under it.
private final class ThumbCell: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("thumb")
    var index = 0
    var onOpen: ((Int) -> Void)?
    private let picture = NSImageView()
    private let caption = NSTextField(labelWithString: "")

    private final class Surface: NSView {
        var onDoubleClick: (() -> Void)?
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { onDoubleClick?() } else { super.mouseDown(with: event) }
        }
    }

    override func loadView() {
        let surface = Surface()
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 6
        surface.onDoubleClick = { [weak self] in
            guard let self else { return }
            self.onOpen?(self.index)
        }
        picture.imageScaling = .scaleProportionallyUpOrDown
        picture.animates = false
        picture.translatesAutoresizingMaskIntoConstraints = false
        caption.font = AppFont.interface(11)
        caption.textColor = NSColor(white: 0.85, alpha: 1)
        caption.alignment = .center
        caption.lineBreakMode = .byTruncatingMiddle
        caption.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(picture)
        surface.addSubview(caption)
        NSLayoutConstraint.activate([
            picture.topAnchor.constraint(equalTo: surface.topAnchor, constant: 6),
            picture.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 6),
            picture.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -6),
            picture.bottomAnchor.constraint(equalTo: caption.topAnchor, constant: -4),
            caption.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 4),
            caption.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -4),
            caption.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -5),
        ])
        view = surface
    }

    override var isSelected: Bool {
        didSet { view.layer?.backgroundColor = isSelected ? NSColor.controlAccentColor.withAlphaComponent(0.55).cgColor : nil }
    }

    func configure(name: String, image: NSImage?) {
        caption.stringValue = name
        picture.image = image
        view.toolTip = name
    }

    func setImage(_ image: NSImage?) { picture.image = image }
}

/// All the pictures of the folder as thumbnails, in rows that fill the window (5 × 2 for ten pictures, say),
/// with a slider for their size. Return opens the picture under the selection.
final class ThumbGridView: NSView, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout {
    static let sizeKey = "viewer.gridSize"
    var names: [String] = []
    /// Gives a thumbnail of about this many pixels for the picture at an index.
    var loadThumb: ((_ index: Int, _ pixels: Int, _ done: @escaping (NSImage?) -> Void) -> Void)?
    var onOpen: ((Int) -> Void)?
    var onLayoutChange: (() -> Void)?
    let collection = NSCollectionView()
    private let flow = NSCollectionViewFlowLayout()
    private let slider = NSSlider(value: 150, minValue: 70, maxValue: 360, target: nil, action: nil)
    private let summary = NSTextField(labelWithString: "")
    private let scroll = NSScrollView()
    private let thumbs = NSCache<NSString, NSImage>()
    private var generation = 0

    var thumbSize: CGFloat { CGFloat(slider.doubleValue) }
    var selectedIndex: Int { collection.selectionIndexPaths.first?.item ?? 0 }

    /// The columns and rows the pictures take at the current size and window width.
    var columnsAndRows: (columns: Int, rows: Int) {
        let room = max(1, scroll.contentSize.width - flow.sectionInset.left - flow.sectionInset.right)
        let step = thumbSize + flow.minimumInteritemSpacing
        let columns = max(1, Int((room + flow.minimumInteritemSpacing) / step))
        return (columns, names.isEmpty ? 0 : (names.count + columns - 1) / columns)
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        translatesAutoresizingMaskIntoConstraints = false
        slider.doubleValue = UserDefaults.standard.object(forKey: Self.sizeKey) as? Double ?? 150
        slider.target = self
        slider.action = #selector(sizeChanged)
        slider.controlSize = .small
        slider.isContinuous = true
        slider.widthAnchor.constraint(equalToConstant: 180).isActive = true
        summary.font = AppFont.interface(12)
        summary.textColor = NSColor(white: 0.8, alpha: 1)
        let small = NSTextField(labelWithString: "▫︎")
        let large = NSTextField(labelWithString: "▢")
        for label in [small, large] { label.textColor = NSColor(white: 0.8, alpha: 1) }
        let hint = NSTextField(labelWithString: L10n.t("grid.hint"))
        hint.font = AppFont.interface(11)
        hint.textColor = NSColor(white: 0.6, alpha: 1)
        let bar = NSStackView(views: [NSTextField(labelWithString: L10n.t("grid.size")), small, slider, large, summary, NSView(), hint])
        for case let label as NSTextField in bar.arrangedSubviews where label !== hint && label !== summary { label.textColor = NSColor(white: 0.8, alpha: 1); label.font = AppFont.interface(12) }
        bar.spacing = 8
        bar.edgeInsets = NSEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        bar.translatesAutoresizingMaskIntoConstraints = false

        flow.minimumInteritemSpacing = 8
        flow.minimumLineSpacing = 8
        flow.sectionInset = NSEdgeInsets(top: 10, left: 12, bottom: 12, right: 12)
        collection.collectionViewLayout = flow
        collection.dataSource = self
        collection.delegate = self
        collection.isSelectable = true
        collection.allowsMultipleSelection = false
        collection.backgroundColors = [.clear]
        collection.register(ThumbCell.self, forItemWithIdentifier: ThumbCell.identifier)
        scroll.documentView = collection
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bar)
        addSubview(scroll)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: topAnchor),
            bar.leadingAnchor.constraint(equalTo: leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: bar.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        applySize()
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("Not used") }

    override func layout() {
        super.layout()
        updateSummary()
    }

    func reload(names: [String], selecting index: Int) {
        self.names = names
        generation += 1
        thumbs.removeAllObjects()
        collection.reloadData()
        select(index)
        updateSummary()
    }

    func select(_ index: Int) {
        guard names.indices.contains(index) else { return }
        let path = IndexPath(item: index, section: 0)
        collection.selectionIndexPaths = [path]
        collection.scrollToItems(at: [path], scrollPosition: .centeredVertically)
    }

    @objc private func sizeChanged() {
        UserDefaults.standard.set(slider.doubleValue, forKey: Self.sizeKey)
        applySize()
    }

    private func applySize() {
        flow.itemSize = NSSize(width: thumbSize, height: thumbSize + 24)
        flow.invalidateLayout()
        updateSummary()
    }

    private func updateSummary() {
        let (columns, rows) = columnsAndRows
        summary.stringValue = names.isEmpty ? "" : L10n.t("grid.summary", String(names.count), String(columns), String(rows))
        onLayoutChange?()
    }

    func numberOfSections(in collectionView: NSCollectionView) -> Int { 1 }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { names.count }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: ThumbCell.identifier, for: indexPath)
        guard let cell = item as? ThumbCell else { return item }
        let index = indexPath.item
        cell.index = index
        cell.onOpen = { [weak self] in self?.onOpen?($0) }
        let pixels = Int(thumbSize * (NSScreen.main?.backingScaleFactor ?? 2))
        let key = "\(index)@\(pixels / 64)" as NSString
        cell.configure(name: names[index], image: thumbs.object(forKey: key))
        guard thumbs.object(forKey: key) == nil else { return cell }
        let current = generation
        loadThumb?(index, pixels) { [weak self, weak cell] image in
            guard let self, self.generation == current, let image else { return }
            self.thumbs.setObject(image, forKey: key)
            if let cell, cell.index == index { cell.setImage(image) }
        }
        return cell
    }
}
