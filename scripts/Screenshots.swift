import AppKit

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
              let photo = detail.subviews.compactMap({ ($0 as? NSScrollView)?.documentView as? ZoomPhoto }).first
        else { throw CaptureError.missingViews }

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
        try waitFor("full photo") { (photo.imageSize?.width ?? 0) >= size.width }
        try capture(window, to: output.appendingPathComponent("photo.jpg"))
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
