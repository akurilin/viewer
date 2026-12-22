import AppKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

// Capture the production browser offscreen so the screenshots contain only the demo album.
@main
@MainActor
struct Screenshots {
    static let columns = 5
    static let rows = 3

    // Fit the whole album with the same spacing as Viewer's default grid.
    static func span(_ count: Int) -> CGFloat {
        CGFloat(count) * GridLayout.defaultSize - GridMetrics.gap + 2 * GridMetrics.inset
    }

    static func main() throws {
        let app = NSApplication.shared
        app.appearance = NSAppearance(named: .darkAqua)
        let album = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let output = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let size = NSSize(width: Style.sidebar + span(columns), height: Style.header + span(rows))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = Style.canvas
        let browser = Browser()
        window.contentViewController = browser
        window.setContentSize(size)
        let root = browser.view
        guard let grid = root.subviews.compactMap({ ($0 as? NSScrollView)?.documentView as? MediaGrid }).first,
              let detail = root.subviews.compactMap({ $0 as? Detail }).first,
              let info = detail.subviews.compactMap({ $0 as? PhotoInfo }).first,
              let photo = detail.subviews.compactMap({ ($0 as? NSScrollView)?.documentView as? ZoomPhoto }).first
        else { throw CaptureError.missingViews }

        try prepareLandscape(in: album)
        browser.openURL(album)
        try waitFor("thumbnails") {
            let visible = grid.visibleItems()
            return visible.count == rows * columns && visible.allSatisfy {
                ($0 as? Tile)?.picture.layer?.contents != nil
            }
        }
        try capture(window, to: output.appendingPathComponent("grid.jpg"))

        // Match the final landscape's 3:2 aspect ratio and wait past the thumbnail placeholder.
        let aspect: CGFloat = 3 / 2
        window.setContentSize(NSSize(width: size.width, height: size.width / aspect + Style.header))
        root.layoutSubtreeIfNeeded()
        grid.show?(grid.numberOfItems(inSection: 0) - 1)
        try waitFor("full photo and info overlay") {
            (photo.imageSize?.width ?? 0) >= size.width && !info.isHidden
        }
        try capture(window, to: output.appendingPathComponent("photo-info.jpg"))
        try scrub(in: window, directory: album.deletingLastPathComponent())
    }

    // The resized JPEG omits EXIF. Restore the published shooting details in the demo album.
    // https://images.unsplash.com/photo-1511300636408-a63a89df3482?fm=json
    // https://unsplash.com/photos/ruWkmt3nU58 supplies the place name.
    static func prepareLandscape(in album: URL) throws {
        let url = album.appendingPathComponent("15 Vestrahorn.jpg")
        let data = NSMutableData()
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CaptureError.render }
        let exif: [CFString: Any] = [
            kCGImagePropertyExifDateTimeOriginal: "2017:11:02 18:51:45",
            kCGImagePropertyExifLensModel: "EF11-24mm f/4L USM",
            kCGImagePropertyExifFocalLength: 12, kCGImagePropertyExifFNumber: 8,
            kCGImagePropertyExifExposureTime: 1.0 / 25, kCGImagePropertyExifISOSpeedRatings: [100]
        ]
        let properties: [CFString: Any] = [
            kCGImagePropertyExifDictionary: exif,
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "Canon EOS 5D Mark IV"],
            kCGImagePropertyIPTCDictionary: [kCGImagePropertyIPTCSubLocation: "Vestrahorn Mountain",
                                            kCGImagePropertyIPTCCountryPrimaryLocationName: "Iceland"],
            kCGImageDestinationLossyCompressionQuality: 0.98
        ]
        CGImageDestinationAddImageFromSource(destination, source, 0, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CaptureError.render }
        // Replace only the temporary hard link, leaving the cached download unchanged.
        try (data as Data).write(to: url, options: .atomic)
    }

    // Capture a single row so the pointer and timestamp stay legible in the README.
    static func scrub(in window: NSWindow, directory: URL) throws {
        let browser = Browser()
        window.contentViewController = browser
        window.setContentSize(NSSize(width: Style.sidebar + 940, height: Style.header + 350))
        guard let grid = browser.view.subviews.compactMap({ ($0 as? NSScrollView)?.documentView as? MediaGrid }).first,
              let layout = grid.collectionViewLayout as? GridLayout else { throw CaptureError.missingViews }
        grid.backgroundColors = [Style.canvas]
        layout.target = 300
        browser.openURL(directory.appendingPathComponent("Clips"))
        try waitFor("clip and neighbors") {
            grid.visibleItems().count == 3 && grid.visibleItems().allSatisfy {
                ($0 as? Tile)?.picture.layer?.contents != nil
            }
        }
        guard let tile = grid.item(at: IndexPath(item: 1, section: 0)) as? Tile,
              let file = tile.file, file.kind == .video else { throw CaptureError.missingViews }
        let picture = tile.picture
        let track = picture.bounds.insetBy(dx: Scrub.trackInset, dy: 0)
        func event(_ type: NSEvent.EventType, _ fraction: CGFloat) -> NSEvent {
            let point = CGPoint(x: track.minX + track.width * fraction, y: 14)
            return NSEvent.mouseEvent(with: type, location: picture.convert(point, to: nil), modifierFlags: [],
                                      timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                      eventNumber: 0, clickCount: 1, pressure: 1)!
        }

        // Drive the same hover, press, drag and release as a real user.
        let steps = 22
        let positions = (0...steps).map { 0.5 - 0.44 * cos(.pi * Double($0) / Double(steps)) }
        let path = positions + positions.dropLast().dropFirst().reversed()
        grid.mouseMoved(with: event(.mouseMoved, path[0]))
        defer { grid.stopHover() }
        guard let preview = picture.subviews.compactMap({ $0 as? VideoPreview }).first,
              let movie = preview.layer?.sublayers?.compactMap({ $0 as? AVPlayerLayer }).first
        else { throw CaptureError.missingViews }
        grid.mouseDown(with: event(.leftMouseDown, path[0]))
        try waitFor("video duration") { (movie.player?.currentItem?.duration.seconds ?? 0) > 0 }
        guard let item = movie.player?.currentItem else { throw CaptureError.missingViews }

        // AppKit's bitmap capture skips the hardware video surface and cursor.
        // Supply the frame at the player's seek time underneath the real timeline.
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file.url))
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        movie.isHidden = true
        preview.layer?.contentsGravity = .resizeAspectFill
        let arrow = NSCursor.arrow
        let pointer = NSImageView(image: arrow.image)
        grid.addSubview(pointer)
        let crop = layout.metrics.frame(0).union(layout.metrics.frame(2)).insetBy(dx: -10, dy: -12)
        for (index, fraction) in path.enumerated() {
            try autoreleasepool {
                let drag = event(.leftMouseDragged, fraction)
                grid.mouseDragged(with: drag)
                let target = fraction * item.duration.seconds
                try waitFor("seek") { abs(item.currentTime().seconds - target) <= 0.16 }
                let time = item.currentTime()
                var frame: CGImage?
                Task { frame = try? await generator.image(at: time).image }
                try waitFor("video frame") { frame != nil }
                preview.layer?.contents = frame
                let point = grid.convert(drag.locationInWindow, from: nil)
                pointer.frame = CGRect(origin: CGPoint(x: point.x - arrow.hotSpot.x, y: point.y - arrow.hotSpot.y),
                                       size: arrow.image.size)
                window.displayIfNeeded()
                guard let bitmap = grid.bitmapImageRepForCachingDisplay(in: crop) else { throw CaptureError.render }
                grid.cacheDisplay(in: crop, to: bitmap)
                guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CaptureError.render }
                try png.write(to: directory.appendingPathComponent(String(format: "%03d.png", index)))
            }
        }
        grid.mouseUp(with: event(.leftMouseUp, path.last!))
    }

    // Pump AppKit while the real folder scan, thumbnails and full-size decode run.
    static func waitFor(_ description: String, until ready: () -> Bool) throws {
        let deadline = Date().addingTimeInterval(30)
        while !ready() {
            guard Date() < deadline else { throw CaptureError.timeout(description) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    static func capture(_ window: NSWindow, to url: URL) throws {
        // Include the title bar and the standard macOS window controls.
        guard let frame = window.contentView?.superview else { throw CaptureError.missingViews }
        frame.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        guard let bitmap = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { throw CaptureError.render }
        frame.cacheDisplay(in: frame.bounds, to: bitmap)
        guard let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.93]) else {
            throw CaptureError.render
        }
        try jpeg.write(to: url)
        print("Saved \(url.lastPathComponent)")
    }

    enum CaptureError: Error { case timeout(String), render, missingViews }
}
