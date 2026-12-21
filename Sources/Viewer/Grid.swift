import AppKit

struct GridMetrics {
    static let gap: CGFloat = 6
    static let inset: CGFloat = 14
    let columns: Int
    let side: CGFloat
    let count: Int
    let width: CGFloat

    init(width: CGFloat, target: CGFloat, count: Int) {
        self.width = width
        self.count = count
        let available = max(1, width - 2 * Self.inset + Self.gap)
        columns = max(1, Int((available / (target + Self.gap)).rounded()))
        side = max(1, available / CGFloat(columns) - Self.gap)
    }

    var pitch: CGFloat { side + Self.gap }
    var height: CGFloat {
        let rows = (count + columns - 1) / columns
        return CGFloat(rows) * pitch - Self.gap + 2 * Self.inset
    }

    func frame(_ index: Int) -> CGRect {
        CGRect(x: Self.inset + CGFloat(index % columns) * pitch,
               y: Self.inset + CGFloat(index / columns) * pitch,
               width: side, height: side).integral
    }

    // Convert a dirty rectangle directly to rows even in a 100,000-item folder.
    func indices(_ rect: CGRect) -> Range<Int> {
        let start = min(count, max(0, Int(floor((rect.minY - Self.inset) / pitch)) * columns))
        let end = min(count, Int(ceil((rect.maxY - Self.inset) / pitch)) * columns)
        return start..<max(start, end)
    }
}

final class GridLayout: NSCollectionViewLayout {
    static let defaultSize: CGFloat = 192
    var target = GridLayout.defaultSize { didSet { invalidateLayout() } }
    private(set) var metrics = GridMetrics(width: 1, target: GridLayout.defaultSize, count: 0)

    override func prepare() {
        super.prepare()
        guard let view = collectionView else { return }
        metrics = GridMetrics(width: view.bounds.width, target: target, count: view.numberOfItems(inSection: 0))
    }

    override var collectionViewContentSize: NSSize { NSSize(width: metrics.width, height: metrics.height) }

    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        newBounds.width != metrics.width
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        metrics.indices(rect).map { attributes($0) }
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> NSCollectionViewLayoutAttributes? {
        attributes(indexPath.item)
    }

    private func attributes(_ index: Int) -> NSCollectionViewLayoutAttributes {
        let attr = NSCollectionViewLayoutAttributes(forItemWith: IndexPath(item: index, section: 0))
        attr.frame = metrics.frame(index)
        return attr
    }
}

final class MediaGrid: NSCollectionView {
    var show: ((Int) -> Void)?
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)) {
            show?(path.item)
        } else {
            super.mouseDown(with: event)
        }
    }
    override func keyDown(with event: NSEvent) {
        if [" ", "\r"].contains(event.charactersIgnoringModifiers), let path = selectionIndexPaths.first {
            show?(path.item)
        } else {
            super.keyDown(with: event)
        }
    }
}

final class Tile: NSCollectionViewItem {
    static let reuseID = NSUserInterfaceItemIdentifier("media")
    private let picture = NSView()
    private let badge = NSTextField(labelWithString: "")
    private let missing = NSImageView()
    private weak var queue: Thumbnails?
    private var request: UUID?
    private var file: Media?

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.cornerRadius = 9
        picture.wantsLayer = true
        picture.layer?.cornerRadius = 7
        picture.layer?.cornerCurve = .continuous
        picture.layer?.masksToBounds = true
        picture.layer?.contentsGravity = .resizeAspectFill
        picture.layer?.backgroundColor = NSColor(white: 0.14, alpha: 1).cgColor
        picture.layer?.minificationFilter = .trilinear
        view.addSubview(picture)
        badge.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        badge.textColor = .white
        badge.alignment = .center
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 5
        badge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.68).cgColor
        picture.addSubview(badge)
        missing.contentTintColor = .secondaryLabelColor
        picture.addSubview(missing)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        picture.frame = isSelected ? view.bounds.insetBy(dx: 3, dy: 3) : view.bounds
        missing.frame = CGRect(x: picture.bounds.midX - 14, y: picture.bounds.midY - 14, width: 28, height: 28)
        badge.frame = CGRect(x: 7, y: 7, width: ceil(badge.intrinsicContentSize.width) + 10, height: 17)
    }

    override var isSelected: Bool {
        didSet {
            view.layer?.backgroundColor = isSelected ? NSColor.controlAccentColor.cgColor : nil
            view.needsLayout = true
        }
    }

    func bind(_ media: Media, queue: Thumbnails) {
        stop()
        self.queue = queue
        file = media
        view.toolTip = media.name
        view.setAccessibilityLabel(media.name)
        picture.layer?.contents = nil
        missing.isHidden = true
        badge.isHidden = media.kind != .video
        badge.stringValue = "▶"
        start()
    }

    func start() {
        guard let file, request == nil, picture.layer?.contents == nil else { return }
        request = queue?.request(file) { [weak self] preview in
            guard let self, self.file == file else { return }
            self.picture.layer?.contents = preview.image
            if let time = preview.duration { self.badge.stringValue = "▶  " + time }
            self.missing.isHidden = preview.image != nil
            self.missing.image = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Preview unavailable")
            self.view.needsLayout = true
        }
    }

    func stop() {
        if let request { queue?.cancel(request) }
        request = nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        stop()
        file = nil
        picture.layer?.contents = nil
    }
}
