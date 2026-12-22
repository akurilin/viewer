import AppKit
import AVFoundation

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
    var fileMenu: ((Media) -> NSMenu?)?
    private var rangeAnchor: Int?
    private weak var hovered: Tile?
    private var preview: VideoPreview?
    private static let infoDelay: Duration = .seconds(2)
    private var pendingInfo: Task<Void, Never>?
    private var info: FileTip?
    private var hoverObservers = [NSObjectProtocol]()
    private lazy var tracking = NSTrackingArea(rect: .zero,
        options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved],
        owner: self, userInfo: nil)

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        // NSCollectionView observes the same clip view to populate newly visible rows.
        // Remove only our hover callbacks, leaving AppKit's scroll observer intact.
        hoverObservers.forEach { center.removeObserver($0) }
        hoverObservers.removeAll()
        guard let window, let clip = enclosingScrollView?.contentView else { stopHover(); return }
        if !trackingAreas.contains(tracking) { addTrackingArea(tracking) }
        clip.postsBoundsChangedNotifications = true
        hoverObservers = [
            center.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
                self?.stopHover()
            },
            center.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                self?.stopHover()
            }
        ]
    }

    private func hideInfo() {
        pendingInfo?.cancel()
        pendingInfo = nil
        info?.removeFromSuperview()
        info = nil
    }

    func stopHover() {
        hideInfo()
        preview?.stop()
        preview = nil
        hovered = nil
    }

    func endHoverIfNeeded(for tile: Tile) {
        if hovered === tile { stopHover() }
    }

    private func track(_ event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard !isHiddenOrHasHiddenAncestor, visibleRect.contains(point),
              let path = indexPathForItem(at: point), let tile = item(at: path) as? Tile,
              let file = tile.file else { stopHover(); return }
        if hovered !== tile {
            stopHover()
            hovered = tile
            if file.kind == .video { preview = VideoPreview(url: file.url, in: tile.picture) }
        }
        preview?.move(tile.picture.convert(point, from: self))

        // One delay per hovered tile. Don't cover the timeline during a scrub or file drag.
        guard pendingInfo == nil, event.type == .mouseMoved || event.type == .mouseEntered else { return }
        pendingInfo = Task { [weak self] in
            do { try await Task.sleep(for: Self.infoDelay) } catch { return }
            guard let self, let tile = self.hovered, let scroll = self.enclosingScrollView else { return }
            let tip = FileTip(file: file, title: tile.title, duration: tile.duration)
            tip.show(beside: tile.view, in: scroll)
            self.info = tip
        }
    }

    override func mouseEntered(with event: NSEvent) {
        if event.trackingArea === tracking { track(event) } else { super.mouseEntered(with: event) }
    }

    override func mouseMoved(with event: NSEvent) {
        track(event)
    }

    override func mouseExited(with event: NSEvent) {
        if event.trackingArea === tracking {
            if preview?.dragging != true { stopHover() }
        } else { super.mouseExited(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        guard let path = indexPathForItem(at: point), let tile = item(at: path) as? Tile,
              let file = tile.file else { return nil }
        stopHover()
        // A context click inside a group acts on the entire selection.
        if !selectionIndexes.contains(path.item) {
            selectionIndexPaths = [path]
            rangeAnchor = path.item
        }
        window?.makeFirstResponder(self)
        return fileMenu?(file)
    }

    override func reloadData() {
        rangeAnchor = nil
        super.reloadData()
    }

    override func mouseDown(with event: NSEvent) {
        hideInfo()
        let path = indexPathForItem(at: convert(event.locationInWindow, from: nil))
        // Select in grid order across row boundaries. Keep the start fixed for repeated Shift-clicks.
        if event.modifierFlags.contains(.shift), let end = path?.item {
            let selected = selectionIndexes
            let start = rangeAnchor.flatMap { selected.contains($0) ? $0 : nil } ?? selected.first ?? end
            rangeAnchor = start
            let range = IndexSet(integersIn: min(start, end)...max(start, end))
            selectionIndexes = event.modifierFlags.contains(.command) ? selected.union(range) : range
            window?.makeFirstResponder(self)
            return
        }
        rangeAnchor = path?.item
        // Let selection gestures work across the entire tile, including a video's timeline.
        if event.modifierFlags.contains(.command) {
            super.mouseDown(with: event)
        } else if event.clickCount == 2, let path {
            show?(path.item)
        } else {
            track(event)
            if preview?.press() != true { super.mouseDown(with: event) }
        }
    }

    // Keep the move-only operation even if a selection modifier is still down.
    override func ignoreModifierKeys(for session: NSDraggingSession) -> Bool { true }

    override func mouseDragged(with event: NSEvent) {
        guard let preview, preview.dragging else { super.mouseDragged(with: event); return }
        preview.move(preview.convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        guard let preview, preview.dragging else { super.mouseUp(with: event); return }
        preview.move(preview.convert(event.locationInWindow, from: nil))
        preview.release()
        track(event)
    }

    override func keyDown(with event: NSEvent) {
        hideInfo()
        if [" ", "\r"].contains(event.charactersIgnoringModifiers), let index = selectionIndexes.first {
            show?(index)
        } else {
            super.keyDown(with: event)
        }
    }
}

final class Tile: NSCollectionViewItem {
    static let reuseID = NSUserInterfaceItemIdentifier("media")
    private static let warning = NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: "Preview unavailable")
    let picture = NSView()
    private let durationBadge = NSTextField(labelWithString: "")
    private let sizeBadge = NSTextField(labelWithString: "")
    private let missing = NSImageView()
    private weak var queue: Thumbnails?
    private var request: UUID?
    private var requestedLimit = 0
    private(set) var file: Media?
    private(set) var duration: String? {
        didSet { durationBadge.stringValue = duration.map { "▶ " + $0 } ?? "▶" }
    }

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
        view.addSubview(picture)
        for badge in [durationBadge, sizeBadge] {
            badge.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            badge.textColor = .white
            badge.alignment = .center
            badge.wantsLayer = true
            badge.layer?.cornerRadius = 5
            badge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.68).cgColor
            picture.addSubview(badge)
        }
        missing.contentTintColor = .secondaryLabelColor
        missing.image = Self.warning
        picture.addSubview(missing)
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        picture.frame = isSelected ? view.bounds.insetBy(dx: 3, dy: 3) : view.bounds
        guard !picture.bounds.isEmpty else { return }
        missing.frame = CGRect(x: picture.bounds.midX - 14, y: picture.bounds.midY - 14, width: 28, height: 28)
        layoutBadges()
        if requestedLimit > 0 { start(side: view.bounds.width) }
    }

    private func layoutBadges() {
        let compact = picture.bounds.width < 100
        let inset: CGFloat = compact ? 4 : 7
        let padding: CGFloat = compact ? 6 : 10
        let height: CGFloat = 17
        let width = ceil(sizeBadge.intrinsicContentSize.width) + padding
        sizeBadge.frame = CGRect(x: picture.bounds.width - inset - width, y: inset, width: width, height: height)
        if !durationBadge.isHidden {
            // Move the runtime to the top left when both labels can't fit in one row.
            let fontSize: CGFloat = compact ? 10 : 11
            if durationBadge.font?.pointSize != fontSize {
                durationBadge.font = .monospacedDigitSystemFont(ofSize: fontSize, weight: .medium)
            }
            let runtimeWidth = min(ceil(durationBadge.intrinsicContentSize.width) + padding,
                                   picture.bounds.width - 2 * inset)
            let fits = inset + runtimeWidth + inset <= sizeBadge.frame.minX
            let y = fits ? inset : picture.bounds.height - inset - height
            durationBadge.frame = CGRect(x: inset, y: y, width: runtimeWidth, height: height)
        }
    }

    override var isSelected: Bool {
        didSet {
            view.layer?.backgroundColor = isSelected ? NSColor.controlAccentColor.cgColor : nil
            view.needsLayout = true
        }
    }

    // AppKit's default drag image reads imageView, but our tiles draw into a layer.
    override var draggingImageComponents: [NSDraggingImageComponent] {
        guard let file else { return [] }
        let icon = NSDraggingImageComponent(key: .icon)
        if let image = queue?.cached(file)?.image {
            icon.contents = image
            icon.frame = AVMakeRect(aspectRatio: CGSize(width: image.width, height: image.height), insideRect: view.bounds)
        } else {
            icon.contents = NSWorkspace.shared.icon(forFile: file.url.path)
            icon.frame = view.bounds
        }
        return [icon]
    }

    func bind(_ media: Media, title: String, queue: Thumbnails) {
        stop()
        self.queue = queue
        file = media
        self.title = title
        duration = nil
        sizeBadge.stringValue = Preview.sizeText(media.size)
        view.setAccessibilityLabel("\(title), \(sizeBadge.stringValue)")
        picture.layer?.contents = nil
        missing.isHidden = true
        durationBadge.isHidden = media.kind != .video
        view.needsLayout = true
    }

    func start(side: CGFloat) {
        guard let file else { return }
        let scale = view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
        let limit = Thumbnails.pixelLimit(side: side, scale: scale)
        guard limit > requestedLimit else { return }
        if let request { queue?.cancel(request) }
        requestedLimit = limit
        request = queue?.request(file, limit: limit) { [weak self] preview in
            guard let self, self.file == file else { return }
            if !preview.interim { self.request = nil }
            self.picture.layer?.contents = preview.image
            if let time = preview.duration {
                self.duration = time
                self.view.needsLayout = true
            }
            self.missing.isHidden = preview.image != nil
        }
    }

    func stop() {
        (collectionView as? MediaGrid)?.endHoverIfNeeded(for: self)
        if let request { queue?.cancel(request) }
        request = nil
        requestedLimit = 0
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        stop()
        file = nil
        picture.layer?.contents = nil
    }
}
