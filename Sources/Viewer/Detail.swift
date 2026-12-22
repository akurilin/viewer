import AppKit
import AVKit

// Still photos go straight to the layer, which scales them on the GPU. NSImageView
// would copy them on the main thread first, so it only plays animated GIFs.
final class ZoomPhoto: NSView {
    var toggle: (() -> Void)?
    private let animation = NSImageView()
    /// Pixel size of what is showing, or of its original when the pixels are reduced.
    private(set) var imageSize: CGSize?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layerContentsPlacement = .scaleProportionallyToFit
        layer?.contentsGravity = .resizeAspect
        // Blend between reduced copies so fine detail doesn't shimmer in a 48 MP photo.
        layer?.minificationFilter = .trilinear
        animation.imageScaling = .scaleProportionallyUpOrDown
        animation.autoresizingMask = [.width, .height]
        addSubview(animation)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ contents: Any, size: CGSize) {
        clear()
        layer?.contents = contents
        imageSize = size
    }

    func play(_ image: NSImage) {
        clear()
        animation.image = image
        animation.animates = true
        imageSize = image.size
    }

    func clear() {
        layer?.contents = nil
        animation.animates = false
        animation.image = nil
        imageSize = nil
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { toggle?() } else { super.mouseDown(with: event) }
    }
}

// Covers the player until its first frame is ready, without catching clicks meant for it.
final class Poster: NSView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layerContentsPlacement = .scaleProportionallyToFit
        layer?.contentsGravity = .resizeAspect
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ image: CGImage?) {
        layer?.contents = image
        isHidden = image == nil
    }
}

final class Detail: WindowSurface {
    let close = Button("square.grid.2x2", "Return to grid (Esc)") {}
    let previous = Button("chevron.left", "Previous (←)") {}
    let next = Button("chevron.right", "Next (→)") {}
    private static let infoKey = "showPhotoInfo"
    private let defaults: UserDefaults
    private let info = Button("info.circle", "Show or hide photo info (I)") {}
    private let overlay = PhotoInfo()
    private let zoom = Button("plus.magnifyingglass", "Actual size or fit (Z)") {}
    private let name = label("", weight: .medium)
    private let counter = label("", size: 12, color: .secondaryLabelColor)
    private let message = label("", size: 15, color: .secondaryLabelColor)
    private let scroll = NSScrollView()
    private let photo = ZoomPhoto()
    private let playerView = AVPlayerView()
    private var video: LoopingVideo?
    let poster = Poster()
    private(set) var file: Media?
    private(set) var index: Int?
    private var load: Task<Void, Never>?
    private var loadingOriginal = false
    private var shown: Photo?
    private let loader = PhotoLoader()
    private var observation: NSKeyValueObservation?
    private var firstFrame: NSKeyValueObservation?
    /// The photo to decode once the open item is on screen.
    var upcoming: Media? { didSet { preloadWhenIdle() } }
    private let spinner = NSProgressIndicator()

    init(defaults: UserDefaults) {
        self.defaults = defaults
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        info.active = defaults.bool(forKey: Self.infoKey)
        info.handler = { [weak self] in self?.toggleInfo() }
        name.alignment = .center
        counter.alignment = .right
        message.alignment = .center
        scroll.drawsBackground = false
        scroll.allowsMagnification = true
        scroll.minMagnification = 1
        scroll.maxMagnification = 32
        scroll.documentView = photo
        photo.toggle = { [weak self] in self?.toggleZoom() }
        zoom.handler = photo.toggle
        playerView.controlsStyle = .floating
        playerView.showsFullScreenToggleButton = false
        spinner.style = .spinning
        spinner.isDisplayedWhenStopped = false
        [close, previous, next, info, zoom, name, counter, scroll, playerView, poster, message, spinner, overlay].forEach(addSubview)
        isHidden = true
        // Zooming by pinch, double-tap or key all move the clip view.
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(sharpen),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var area: CGRect {
        CGRect(x: 0, y: Style.header, width: bounds.width, height: max(1, bounds.height - Style.header))
    }

    /// Screen pixels available to a photo at fit size.
    private var viewport: CGSize {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        return CGSize(width: max(1, area.width) * scale, height: area.height * scale)
    }

    override func layout() {
        super.layout()
        let w = bounds.width
        let area = area
        close.frame = CGRect(x: 86, y: 12, width: 34, height: 32)
        previous.frame = CGRect(x: 126, y: 12, width: 30, height: 32)
        next.frame = CGRect(x: 157, y: 12, width: 30, height: 32)
        info.frame = CGRect(x: w - 88, y: 12, width: 34, height: 32)
        zoom.frame = CGRect(x: w - 50, y: 12, width: 34, height: 32)
        name.frame = CGRect(x: 194, y: 19, width: w - 388, height: 20)
        counter.frame = CGRect(x: w - 186, y: 20, width: 90, height: 20)
        if scroll.frame != area {
            scroll.magnification = 1
            scroll.frame = area
            photo.frame = CGRect(origin: .zero, size: area.size)
            sharpen()
        }
        playerView.frame = area
        poster.frame = area
        message.frame = CGRect(x: 16, y: area.midY - 10, width: w - 32, height: 24)
        spinner.frame = CGRect(x: area.midX - 12, y: area.midY - 12, width: 24, height: 24)
    }

    // Moving to a Retina display needs more pixels without changing the layout.
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        sharpen()
    }

    func toggleInfo() {
        guard let file, file.kind == .image else { return }
        info.active.toggle()
        defaults.set(info.active, forKey: Self.infoKey)
        overlay.show(info.active ? file : nil)
    }

    func toggleZoom() {
        guard let size = photo.imageSize, let screen = window?.backingScaleFactor else { return }
        let pixels = max(size.width / scroll.bounds.width, size.height / scroll.bounds.height) / screen
        let scale: CGFloat = scroll.magnification > 1 ? 1 : min(scroll.maxMagnification, pixels > 1 ? pixels : 2)
        scroll.setMagnification(scale, centeredAt: NSPoint(x: photo.bounds.midX, y: photo.bounds.midY))
        zoom.image = symbol(scale == 1 ? "plus.magnifyingglass" : "minus.magnifyingglass")
    }

    func stop() {
        overlay.show(nil)
        load?.cancel()
        load = nil
        loadingOriginal = false
        observation = nil
        firstFrame = nil
        video = nil
        playerView.player = nil
        file = nil
        index = nil
        upcoming = nil
        shown = nil
        photo.clear()
        poster.show(nil)
        scroll.magnification = 1
        spinner.stopAnimation(nil)
    }

    /// Leave the viewer and release the decoded photos it kept for the arrow keys.
    func finish() {
        stop()
        loader.clear()
        isHidden = true
    }

    func updatePosition(index: Int?, total: Int) {
        self.index = index
        // A file opened from Finder can be on screen before its neighbors are known.
        counter.stringValue = index.map { "\($0 + 1) / \(total)" } ?? ""
        previous.isEnabled = index.map { $0 > 0 } ?? false
        next.isEnabled = index.map { $0 + 1 < total } ?? false
    }

    func show(_ file: Media, title: String, index: Int?, total: Int, placeholder: CGImage?) {
        stop()
        self.file = file
        isHidden = false
        name.stringValue = title
        updatePosition(index: index, total: total)
        message.isHidden = true
        zoom.image = symbol("plus.magnifyingglass")
        info.isHidden = file.kind == .video
        if info.active && file.kind == .image { overlay.show(file) }
        zoom.isHidden = file.kind == .video
        scroll.isHidden = file.kind == .video
        playerView.isHidden = file.kind == .image
        spinner.startAnimation(nil)
        if file.kind == .video {
            let item = AVPlayerItem(url: file.url)
            let playback = LoopingVideo(item: item, muted: false)
            video = playback
            playerView.player = playback.player
            poster.show(placeholder)
            firstFrame = playerView.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] view, _ in
                Task { @MainActor in
                    guard let self, self.video === playback, view.isReadyForDisplay else { return }
                    self.poster.show(nil)
                }
            }
            observation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                Task { @MainActor in
                    guard let self, self.playerView.player?.currentItem === item else { return }
                    if item.status == .readyToPlay { self.spinner.stopAnimation(nil) }
                    if item.status == .failed {
                        self.video = nil
                        self.playerView.player = nil
                        self.fail()
                    }
                }
            }
            playback.player.play()
        } else if let ready = loader.cached(file, covering: viewport) {
            spinner.stopAnimation(nil)
            present(ready)
        } else {
            // Present pixels immediately while the photo decodes.
            if let placeholder {
                photo.show(placeholder, size: CGSize(width: placeholder.width, height: placeholder.height))
                spinner.stopAnimation(nil)
            }
            loadPhoto(file, covering: viewport)
        }
    }

    /// Another app saved over the open photo. Keep the old pixels up until the new ones are ready.
    func reload(_ file: Media) {
        guard self.file?.kind == .image, file.kind == .image else { return }
        self.file = file
        if info.active { overlay.show(file) }
        shown = nil
        loadPhoto(file, covering: scroll.magnification > 1 ? nil : viewport, replacing: true)
    }

    private func loadPhoto(_ file: Media, covering viewport: CGSize?, replacing: Bool = false) {
        load?.cancel()
        loadingOriginal = viewport == nil
        load = Task { [weak self, loader] in
            let animated = file.fileExtension == "gif"
            let animation = animated ? await loader.animation(file) : nil
            let decoded = animated ? nil : await loader.load(file, covering: viewport)
            guard let self, !Task.isCancelled else { return }
            load = nil
            loadingOriginal = false
            spinner.stopAnimation(nil)
            if let animation {
                message.isHidden = true
                photo.play(animation)
            } else if let decoded {
                message.isHidden = true
                present(decoded)
            } else if shown == nil {
                // Never pass off the previous version as the file that is there now.
                if replacing { photo.clear() }
                fail()
            }
            preloadWhenIdle()
        }
    }

    private func present(_ decoded: Photo) {
        shown = decoded
        photo.show(decoded.contents, size: decoded.size)
        sharpen()
    }

    // Large JPEGs open at reduced size. Fetch the original once zooming needs its pixels,
    // or a larger version after the window grows. Dragging a window edge asks on every frame,
    // so let a running decode finish. `present` checks again. Only zooming interrupts it.
    @objc private func sharpen() {
        guard let file, let shown, !shown.isComplete else { return }
        let needed = scroll.magnification > 1 ? nil : viewport
        guard !shown.covers(needed), load == nil || (needed == nil && !loadingOriginal) else { return }
        loadPhoto(file, covering: needed)
    }

    private func preloadWhenIdle() {
        guard file != nil, load == nil, let upcoming, upcoming.kind == .image, upcoming.fileExtension != "gif" else { return }
        loader.preload(upcoming, covering: viewport, alongside: shown?.bytes ?? 0)
    }

    private func fail() {
        spinner.stopAnimation(nil)
        playerView.isHidden = true
        poster.show(nil)
        message.stringValue = "Unable to open this file. Its format or codec may be unsupported."
        message.isHidden = false
    }

    func togglePlayback() {
        guard let player = playerView.player else { return }
        if player.rate > 0 {
            player.pause()
        } else {
            if let item = player.currentItem, item.currentTime() >= item.duration { player.seek(to: .zero) }
            player.play()
        }
    }
}
