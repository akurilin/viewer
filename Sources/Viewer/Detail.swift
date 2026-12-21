import AppKit
import AVKit

// A burst of arrow keys should never decompress a whole run of RAW files in parallel.
private actor PhotoDecoder {
    func decode(_ file: Media, animated: Bool) -> NSImage? {
        guard !Task.isCancelled else { return nil }
        if animated { return NSImage(contentsOf: file.url) }
        guard let image = Preview.photo(file.url, limit: Int(Int32.max)) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}

final class ZoomPhoto: NSImageView {
    var toggle: (() -> Void)?
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { toggle?() } else { super.mouseDown(with: event) }
    }
}

final class Detail: WindowSurface {
    let close = Button("square.grid.2x2", "Return to grid (Esc)") {}
    let previous = Button("chevron.left", "Previous (←)") {}
    let next = Button("chevron.right", "Next (→)") {}
    private let zoom = Button("plus.magnifyingglass", "Actual size or fit (Z)") {}
    private let name = label("", weight: .medium)
    private let counter = label("", size: 12, color: .secondaryLabelColor)
    private let message = label("", size: 15, color: .secondaryLabelColor)
    private let scroll = NSScrollView()
    private let photo = ZoomPhoto()
    private let extra = ExtraPlayer()
    private let playerView = AVPlayerView()
    private var video: LoopingVideo?
    private var load: Task<NSImage?, Never>?
    private var observation: NSKeyValueObservation?
    private let decoder = PhotoDecoder()
    private let spinner = NSProgressIndicator()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        name.alignment = .center
        counter.alignment = .right
        message.alignment = .center
        scroll.drawsBackground = false
        scroll.allowsMagnification = true
        scroll.minMagnification = 1
        scroll.maxMagnification = 32
        scroll.documentView = photo
        photo.imageScaling = .scaleProportionallyUpOrDown
        photo.toggle = { [weak self] in self?.toggleZoom() }
        zoom.handler = photo.toggle
        playerView.controlsStyle = .floating
        playerView.showsFullScreenToggleButton = false
        spinner.style = .spinning
        spinner.isDisplayedWhenStopped = false
        [close, previous, next, zoom, name, counter, scroll, playerView, extra, message, spinner].forEach(addSubview)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let w = bounds.width
        close.frame = CGRect(x: 86, y: 12, width: 34, height: 32)
        previous.frame = CGRect(x: 126, y: 12, width: 30, height: 32)
        next.frame = CGRect(x: 157, y: 12, width: 30, height: 32)
        zoom.frame = CGRect(x: w - 50, y: 12, width: 34, height: 32)
        name.frame = CGRect(x: 194, y: 19, width: w - 388, height: 20)
        counter.frame = CGRect(x: w - 186, y: 20, width: 122, height: 20)
        let area = CGRect(x: 0, y: Style.header, width: w, height: bounds.height - Style.header)
        if scroll.frame != area {
            scroll.magnification = 1
            scroll.frame = area
            photo.frame = CGRect(origin: .zero, size: area.size)
        }
        playerView.frame = area
        extra.frame = area
        message.frame = CGRect(x: 16, y: area.midY - 10, width: w - 32, height: 24)
        spinner.frame = CGRect(x: area.midX - 12, y: area.midY - 12, width: 24, height: 24)
    }

    func toggleZoom() {
        guard let image = photo.image, let screen = window?.backingScaleFactor else { return }
        let pixels = max(image.size.width / scroll.bounds.width, image.size.height / scroll.bounds.height) / screen
        let scale: CGFloat = scroll.magnification > 1 ? 1 : min(scroll.maxMagnification, pixels > 1 ? pixels : 2)
        scroll.setMagnification(scale, centeredAt: NSPoint(x: photo.bounds.midX, y: photo.bounds.midY))
        zoom.image = symbol(scale == 1 ? "plus.magnifyingglass" : "minus.magnifyingglass")
    }

    func stop() {
        extra.stop()
        load?.cancel()
        load = nil
        observation = nil
        video = nil
        playerView.player = nil
        photo.animates = false
        photo.image = nil
        scroll.magnification = 1
        spinner.stopAnimation(nil)
    }

    func updatePosition(index: Int, total: Int) {
        counter.stringValue = "\(index + 1) / \(total)"
        previous.isEnabled = index > 0
        next.isEnabled = index + 1 < total
    }

    func show(_ file: Media, index: Int, total: Int, placeholder: CGImage?) {
        stop()
        isHidden = false
        name.stringValue = file.name
        updatePosition(index: index, total: total)
        message.isHidden = true
        zoom.image = symbol("plus.magnifyingglass")
        zoom.isHidden = file.kind == .video
        scroll.isHidden = file.kind == .video
        playerView.isHidden = file.kind == .image
        spinner.startAnimation(nil)
        if file.kind == .video {
            let item = AVPlayerItem(url: file.url)
            let playback = LoopingVideo(item: item, muted: false)
            video = playback
            playerView.player = playback.player
            observation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                Task { @MainActor in
                    guard let self, self.playerView.player?.currentItem === item else { return }
                    if item.status != .unknown { self.spinner.stopAnimation(nil) }
                    if item.status == .failed {
                        self.video = nil
                        self.playerView.player = nil
                        self.playerView.isHidden = true
                        self.spinner.startAnimation(nil)
                        self.extra.start(file.url) { [weak self] in
                            self?.spinner.stopAnimation(nil)
                        } failed: { [weak self] in self?.fail() }
                    }
                }
            }
            playback.player.play()
        } else {
            // Present pixels immediately while the original decodes for zooming.
            if let placeholder {
                photo.image = NSImage(cgImage: placeholder, size: .zero)
                spinner.stopAnimation(nil)
            }
            // Decode the original only for the focused photo, preserving orientation.
            let gif = file.url.pathExtension.lowercased() == "gif"
            let task = Task(priority: .userInitiated) { await decoder.decode(file, animated: gif) }
            load = task
            Task {
                let image = await task.value
                guard !task.isCancelled else { return }
                spinner.stopAnimation(nil)
                guard let image else { fail(); return }
                photo.image = image
                photo.animates = gif
            }
        }
    }

    private func fail() {
        spinner.stopAnimation(nil)
        playerView.isHidden = true
        message.stringValue = "Unable to open this file. Its format or codec may be unsupported."
        message.isHidden = false
    }

    func togglePlayback() {
        guard let player = playerView.player else { extra.toggle(); return }
        if player.rate > 0 {
            player.pause()
        } else {
            if let item = player.currentItem, item.currentTime() >= item.duration { player.seek(to: .zero) }
            player.play()
        }
    }
}
