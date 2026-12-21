import AppKit
import AVFoundation

// Tile coordinates start at the bottom left. Only pressing inside the band starts a drag.
struct Scrub {
    static let band: CGFloat = 0.20
    static let trackInset: CGFloat = 7
    private(set) var target: Double?
    private(set) var dragging = false
    private(set) var pending: Double?

    mutating func move(_ point: CGPoint, in bounds: CGRect) {
        guard dragging || (bounds.contains(point) && point.y <= bounds.minY + bounds.height * Self.band) else {
            target = nil
            return
        }
        let track = bounds.insetBy(dx: Self.trackInset, dy: 0)
        target = min(1, max(0, (point.x - track.minX) / max(1, track.width)))
        if dragging { pending = target }
    }

    mutating func press() -> Bool {
        guard let target else { return false }
        dragging = true
        pending = target
        return true
    }

    mutating func release() { dragging = false }

    // Consume the latest pointer position only when the decoder is ready for a seek.
    mutating func takeSeek(duration: Double) -> Double? {
        guard let pending, duration.isFinite, duration > 0 else { return nil }
        self.pending = nil
        // Seeking to the duration itself can leave the player showing a blank frame.
        let lastFrame = max(0, duration - 1.0 / 60)
        return min(pending * duration, lastFrame)
    }
}

// Only the hovered cell owns a player. Clicks still reach the collection view.
final class VideoPreview: NSView {
    private let url: URL
    private var video: LoopingVideo?
    private let movie = AVPlayerLayer()
    private let timeline = Timeline()
    private var extra: ExtraPlayer?
    private var timer: Timer?
    private var seeking = false
    private var paused = false
    private var scrub = Scrub()
    var dragging: Bool { scrub.dragging }
    private static let updatesPerSecond = 30.0

    init(url: URL, in picture: NSView) {
        self.url = url
        super.init(frame: picture.bounds)
        autoresizingMask = [.width, .height]
        wantsLayer = true
        movie.videoGravity = .resizeAspectFill
        movie.frame = bounds
        movie.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(movie)
        timeline.frame = bounds
        timeline.autoresizingMask = [.width, .height]
        addSubview(timeline)
        picture.addSubview(self)

        // Skip decoder setup for tiles the pointer merely crosses on its way elsewhere.
        let delay = Timer(timeInterval: 0.08, repeats: false) { [weak self] _ in self?.start() }
        timer = delay
        RunLoop.main.add(delay, forMode: .common)
    }

    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func start() {
        let playback = LoopingVideo(item: AVPlayerItem(url: url), muted: true)
        video = playback
        movie.player = playback.player
        // A press can come before the video loads. Remember it so releasing starts playback.
        paused = scrub.dragging
        if !paused { playback.player.play() }
        let clock = Timer(timeInterval: 1 / Self.updatesPerSecond, repeats: true) { [weak self] _ in self?.tick() }
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        video = nil
        movie.player = nil
        extra?.stop()
        removeFromSuperview()
    }

    func move(_ point: NSPoint) {
        scrub.move(point, in: bounds)
        timeline.target = scrub.target
    }

    func press() -> Bool {
        guard scrub.press() else { return false }
        timeline.dragging = true
        tick()
        return true
    }

    func release() {
        scrub.release()
        timeline.dragging = false
        tick()
    }

    private func tick() {
        let duration: Double
        let elapsed: Double
        if let extra {
            guard let times = extra.previewTimes() else { return }
            duration = times.duration
            elapsed = times.elapsed
        } else {
            guard let item = video?.player.currentItem else { return }
            if item.status == .failed {
                video = nil
                movie.player = nil
                let fallback = ExtraPlayer(preview: true)
                extra = fallback
                paused = false
                fallback.frame = bounds
                fallback.autoresizingMask = [.width, .height]
                addSubview(fallback, positioned: .below, relativeTo: timeline)
                fallback.start(url, ready: {}, failed: { [weak self] in self?.stop() })
                return
            }
            guard item.status == .readyToPlay else { return }
            duration = item.duration.seconds
            elapsed = item.currentTime().seconds
        }
        guard duration.isFinite, duration > 0, elapsed.isFinite else { return }
        timeline.duration = duration
        timeline.progress = min(1, max(0, elapsed / duration))

        if paused != scrub.dragging {
            paused = scrub.dragging
            if let extra { extra.pausePreview(paused) }
            else if paused { video?.player.pause() }
            else { video?.player.play() }
        }
        guard !seeking else { return }
        if let seconds = scrub.takeSeek(duration: duration) {
            if let extra { extra.seekPreview(to: seconds) }
            else { seek(to: seconds) }
        }
    }

    private func seek(to seconds: Double) {
        guard let player = video?.player else { return }
        seeking = true
        let position = CMTime(seconds: seconds, preferredTimescale: 600)
        // Use a nearby frame while dragging, then land exactly when the button comes up.
        let tolerance = scrub.dragging ? CMTime(seconds: 0.15, preferredTimescale: 600) : .zero
        player.seek(to: position, toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] _ in
            Task { @MainActor in self?.seeking = false }
        }
    }
}

// The pointer marker indicates the requested time. The filled line shows actual playback.
private final class Timeline: NSView {
    var progress = 0.0 { didSet { if target != nil && progress != oldValue { needsDisplay = true } } }
    var duration = 0.0
    var target: Double? { didSet { if target != oldValue { needsDisplay = true } } }
    var dragging = false { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        guard let target else { return }
        let height = bounds.height * Scrub.band
        let shade = NSGradient(starting: NSColor.black.withAlphaComponent(0.78), ending: .clear)
        shade?.draw(in: CGRect(x: 0, y: 0, width: bounds.width, height: max(38, height + 8)), angle: 90)

        let rail = CGRect(x: Scrub.trackInset, y: max(6, height * 0.24),
                          width: bounds.width - 2 * Scrub.trackInset, height: 3)
        NSColor.white.withAlphaComponent(0.4).setFill()
        NSBezierPath(roundedRect: rail, xRadius: 1.5, yRadius: 1.5).fill()
        Style.tint.setFill()
        let fill = rail.divided(atDistance: rail.width * (dragging ? target : progress), from: .minXEdge).slice
        NSBezierPath(roundedRect: fill, xRadius: 1.5, yRadius: 1.5).fill()
        let x = rail.minX + rail.width * target
        let radius: CGFloat = dragging ? 5 : 4
        NSColor.white.setFill()
        NSBezierPath(ovalIn: CGRect(x: x - radius, y: rail.midY - radius, width: radius * 2, height: radius * 2)).fill()

        let text = duration > 0 ? Preview.clockText(target * duration) : "–:––"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let size = text.size(withAttributes: attributes)
        let left = max(rail.minX, min(rail.maxX - size.width, x - size.width / 2))
        text.draw(at: CGPoint(x: left, y: rail.maxY + 5), withAttributes: attributes)
    }
}
