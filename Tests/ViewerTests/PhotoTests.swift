import AppKit
import ImageIO
import IOSurface
import UniformTypeIdentifiers
import XCTest
@testable import Viewer

final class PhotoTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: root) }

    // Four differently colored quadrants make any wrong rotation or mirroring visible.
    private func quadrants(_ width: Int, _ height: Int, tint: CGFloat = 0) throws -> CGImage {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let colors: [[CGFloat]] = [[0.9, 0.1, tint], [0.1, 0.8, tint], [0.1, 0.2, 0.9], [0.8, 0.8, 0.2]]
        for (index, color) in colors.enumerated() {
            context.setFillColor(CGColor(colorSpace: space, components: color + [1])!)
            context.fill(CGRect(x: index % 2 * width / 2, y: index / 2 * height / 2, width: width / 2, height: height / 2))
        }
        return try XCTUnwrap(context.makeImage())
    }

    @discardableResult
    private func write(_ image: CGImage, _ name: String, _ type: UTType, _ options: [CFString: Any] = [:]) throws -> URL {
        let url = root.appendingPathComponent(name)
        let output = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(output, image, options as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(output))
        return url
    }

    /// Average color near the center of each quadrant, converted to sRGB.
    private func samples(_ contents: Any) throws -> [[Int]] {
        let image: CIImage
        if let surface = contents as? IOSurface {
            image = CIImage(ioSurface: unsafeBitCast(surface, to: IOSurfaceRef.self))
        } else {
            image = CIImage(cgImage: contents as! CGImage)
        }
        let context = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!])
        return [(0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)].map { x, y in
            var pixel = [UInt8](repeating: 0, count: 4)
            let point = CGRect(x: (image.extent.width * x).rounded(), y: (image.extent.height * y).rounded(), width: 1, height: 1)
            context.render(image, toBitmap: &pixel, rowBytes: 4, bounds: point, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
            return pixel.prefix(3).map(Int.init)
        }
    }

    private func assertSameColors(_ lhs: Any, _ rhs: Any, _ message: String, line: UInt = #line) throws {
        for (a, b) in zip(try samples(lhs), try samples(rhs)) {
            for (x, y) in zip(a, b) { XCTAssertLessThanOrEqual(abs(x - y), 3, "\(message): \(a) vs \(b)", line: line) }
        }
    }

    // ImageIO's own upright decode is the reference for both rotation and color.
    func testSurfacesMatchImageIOForEveryOrientation() throws {
        let image = try quadrants(1600, 1200)
        for orientation in 1...8 {
            let url = try write(image, "\(orientation).jpg", .jpeg, [kCGImagePropertyOrientation: orientation])
            let expected = try XCTUnwrap(Preview.photo(url, limit: Int(Int32.max)))
            let size = CGSize(width: expected.width, height: expected.height)
            let full = try XCTUnwrap(Photo.decode(url, covering: nil))
            XCTAssertTrue(full.contents is IOSurface)
            XCTAssertTrue(full.isComplete)
            XCTAssertEqual(full.size, size)
            try assertSameColors(full.contents, expected, "orientation \(orientation)")

            let viewport = CGSize(width: 500, height: 500)
            let reduced = try XCTUnwrap(Photo.decode(url, covering: viewport))
            XCTAssertEqual(reduced.size, size)
            XCTAssertEqual(max(reduced.decoded.width, reduced.decoded.height), 800)
            XCTAssertTrue(reduced.covers(viewport))
            XCTAssertFalse(reduced.covers(nil))
            try assertSameColors(reduced.contents, expected, "reduced orientation \(orientation)")
        }
    }

    func testOtherFormatsKeepTheirColors() throws {
        let image = try quadrants(400, 300)
        func converted(_ space: CFString, bits: Int, _ info: UInt32) throws -> CGImage {
            let context = try XCTUnwrap(CGContext(data: nil, width: 400, height: 300, bitsPerComponent: bits, bytesPerRow: 0,
                                                  space: CGColorSpace(name: space)!, bitmapInfo: info))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 400, height: 300))
            return try XCTUnwrap(context.makeImage())
        }
        let gray = try converted(CGColorSpace.genericGrayGamma2_2, bits: 8, CGImageAlphaInfo.none.rawValue)
        let cmyk = try converted(CGColorSpace.genericCMYK, bits: 8, CGImageAlphaInfo.none.rawValue)
        let deep = try converted(CGColorSpace.displayP3, bits: 16, CGImageAlphaInfo.noneSkipLast.rawValue)
        let files = [try write(image, "p3.png", .png), try write(gray, "gray.jpg", .jpeg), try write(gray, "gray.png", .png),
                     try write(cmyk, "cmyk.jpg", .jpeg), try write(deep, "deep.png", .png), try write(deep, "deep.tiff", .tiff),
                     try write(image, "p3.heic", .heic), try write(image, "p3.avif", XCTUnwrap(UTType("public.avif")))]
        for url in files {
            let photo = try XCTUnwrap(Photo.decode(url, covering: nil), url.lastPathComponent)
            XCTAssertEqual(photo.contents is IOSurface, !["heic", "avif"].contains(url.pathExtension), url.lastPathComponent)
            try assertSameColors(photo.contents, try XCTUnwrap(Preview.photo(url, limit: 400)), url.lastPathComponent)
        }
        XCTAssertNil(Photo.decode(files[0], covering: nil, budget: 1000))
    }

    @MainActor
    func testEmbeddedPreviewArrivesBeforeSharpThumbnail() async throws {
        let url = try write(try quadrants(2400, 1800), "Phone.heic", .heic, [kCGImageDestinationEmbedThumbnail: true])
        let file = try XCTUnwrap(Media.read(url))
        let queue = Thumbnails()
        let sharp = expectation(description: "sharp thumbnail")
        var sides = [Int]()
        _ = queue.request(file, limit: 512) { preview in
            sides.append(preview.longSide)
            XCTAssertEqual(preview.interim, preview.longSide < 512)
            if !preview.interim { sharp.fulfill() }
        }
        await fulfillment(of: [sharp], timeout: 5)
        XCTAssertEqual(sides, [320, 512])
        XCTAssertNotNil(queue.cached(file, limit: 512))
    }

    @MainActor
    func testOpenedFileShowsBeforeItsFolderAndTracksEdits() async throws {
        _ = NSApplication.shared
        for index in 0..<400 { try Data().write(to: root.appendingPathComponent("Photo \(index).png")) }
        let url = try write(try quadrants(1600, 1200), "Photo 200.png", .png)
        let neighbor = try write(try quadrants(1600, 1200), "Photo 201.jpg", .jpeg)
        try FileManager.default.removeItem(at: root.appendingPathComponent("Photo 201.png"))

        let browser = Browser()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1050, height: 700),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentViewController = browser
        window.setContentSize(NSSize(width: 1050, height: 700))
        defer { window.contentViewController = nil }
        let views = browser.view.subviews
        let grid = try XCTUnwrap(views.compactMap { ($0 as? NSScrollView)?.documentView as? MediaGrid }.first)
        let detail = try XCTUnwrap(views.compactMap { $0 as? Detail }.first)
        let photo = try XCTUnwrap(detail.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? ZoomPhoto }.first)
        func waitFor(_ description: String, _ condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(4)
            while !condition() {
                guard ContinuousClock.now < deadline else { return XCTFail("Timed out waiting for \(description)") }
                try await Task.sleep(for: .milliseconds(5))
            }
        }
        func press(_ key: Int) throws {
            let text = String(UnicodeScalar(key)!)
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
                isARepeat: false, keyCode: 0))
            XCTAssertTrue(browser.handleKey(event))
        }

        browser.openURL(url)
        XCTAssertFalse(detail.isHidden, "The photo must not wait for its folder")
        XCTAssertFalse(browser.validateMenuItem(browser.trashItem()))
        // Changes while the folder loads used to discard the file that was being opened.
        // Keep them coming so some land during the scan and some during the sort.
        let added = 40
        for index in 0..<added {
            try Data().write(to: root.appendingPathComponent("Added \(index).png"))
            try await Task.sleep(for: .milliseconds(2))
        }
        try await waitFor("folder listing") { grid.numberOfItems(inSection: 0) == 400 + added && photo.layer?.contents != nil }
        XCTAssertFalse(detail.isHidden)
        XCTAssertTrue(detail.previous.isEnabled && detail.next.isEnabled)

        // Saving over the open photo replaces its pixels in place.
        let before = photo.layer?.contents as AnyObject
        let edited = try write(try quadrants(1200, 1600, tint: 0.5), "edit.tmp", .png)
        _ = try FileManager.default.replaceItemAt(url, withItemAt: edited)
        try await waitFor("edited photo") { photo.imageSize == CGSize(width: 1200, height: 1600) }
        XCTAssertFalse(photo.layer?.contents as AnyObject === before)

        // Give the neighbor time to decode. It must then appear without a wait.
        XCTAssertEqual(detail.upcoming?.name, neighbor.lastPathComponent)
        try await Task.sleep(for: .milliseconds(400))
        try press(NSRightArrowFunctionKey)
        XCTAssertTrue(photo.layer?.contents is IOSurface, "The preloaded photo should show in the same frame")
        XCTAssertEqual(photo.imageSize, CGSize(width: 1600, height: 1200))
        try press(NSLeftArrowFunctionKey)
        XCTAssertEqual(detail.upcoming?.name, "Photo 199.png")
        try press(0x1B)
        XCTAssertTrue(detail.isHidden)
        XCTAssertNil(photo.layer?.contents)
        let selected = try XCTUnwrap(grid.selectionIndexPaths.first)
        XCTAssertEqual((grid.item(at: selected) as? Tile)?.file?.name, "Photo 200.png")
    }

    // Joining a preload and then preloading the next photo used to throw the joined one away.
    @MainActor
    func testJoinedPreloadStaysReadyForSteppingBack() async throws {
        let files = try ["A.jpg", "B.jpg"].map { try XCTUnwrap(Media.read(write(try quadrants(3000, 2000), $0, .jpeg))) }
        let viewport = CGSize(width: 2800, height: 1800)
        let loader = PhotoLoader()
        loader.preload(files[0], covering: viewport)
        let joined = await loader.load(files[0], covering: viewport)
        XCTAssertNotNil(joined)
        loader.preload(files[1], covering: viewport)
        XCTAssertNotNil(loader.cached(files[0], covering: viewport))
        loader.clear()
        XCTAssertNil(loader.cached(files[0], covering: viewport))
    }

    @MainActor
    func testDetailSharpensWhileResizingAndReportsBadSaves() async throws {
        _ = NSApplication.shared
        let detail = Detail()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 300, height: 260),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = detail
        defer { detail.finish(); window.contentView = nil }
        let photo = try XCTUnwrap(detail.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? ZoomPhoto }.first)
        func pixels() -> Int { (photo.layer?.contents as? IOSurface)?.width ?? 0 }
        func errorShown() -> Bool { detail.subviews.contains { ($0 as? NSTextField)?.stringValue.hasPrefix("Unable") == true && !$0.isHidden } }
        func waitFor(_ description: String, _ condition: () -> Bool) async throws {
            let deadline = ContinuousClock.now + .seconds(3)
            while !condition() {
                guard ContinuousClock.now < deadline else { return XCTFail("Timed out waiting for \(description)") }
                try await Task.sleep(for: .milliseconds(5))
            }
        }

        let url = try write(try quadrants(8000, 6000), "Large.jpg", .jpeg)
        detail.show(try XCTUnwrap(Media.read(url)), index: 0, total: 1, placeholder: nil)
        window.layoutIfNeeded()
        try await waitFor("reduced photo") { pixels() > 0 }
        let reduced = pixels()
        XCTAssertLessThan(reduced, 8000)
        // Resize on every frame, as a drag does. The photo must not wait for it to stop.
        var sharpened = false
        for step in 0..<120 where !sharpened {
            window.setContentSize(NSSize(width: 1200 + step, height: 900))
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(8))
            sharpened = pixels() > reduced
        }
        XCTAssertTrue(sharpened)
        detail.toggleZoom()
        try await waitFor("original pixels after zooming") { pixels() == 8000 }

        func save(_ data: Data) throws -> Media {
            try data.write(to: url, options: .atomic)
            return try XCTUnwrap(Media.read(url))
        }
        detail.reload(try save(Data("broken".utf8)))
        try await waitFor("error for a damaged save") { errorShown() && photo.layer?.contents == nil }
        let repaired = try write(try quadrants(900, 600), "Repaired.jpg", .jpeg)
        detail.reload(try save(Data(contentsOf: repaired)))
        try await waitFor("recovery") { !errorShown() && pixels() == 900 }
    }

    // Without a window the browser has nowhere to show its alert, so this stays silent.
    @MainActor
    func testUnlistableFolderReturnsToThePreviousGrid() async throws {
        _ = NSApplication.shared
        let manager = FileManager.default
        let album = root.appendingPathComponent("Album", isDirectory: true)
        let sealed = root.appendingPathComponent("Sealed", isDirectory: true)
        for folder in [album, sealed] { try manager.createDirectory(at: folder, withIntermediateDirectories: false) }
        for index in 0..<3 { try Data().write(to: album.appendingPathComponent("\(index).png")) }
        let photo = sealed.appendingPathComponent("Photo.png")
        try manager.moveItem(at: write(try quadrants(64, 64), "Photo.png", .png), to: photo)
        // Files can be opened by name, but the folder can't be listed.
        try manager.setAttributes([.posixPermissions: 0o311], ofItemAtPath: sealed.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sealed.path) }

        let browser = Browser()
        let views = browser.view.subviews
        let grid = try XCTUnwrap(views.compactMap { ($0 as? NSScrollView)?.documentView as? MediaGrid }.first)
        let detail = try XCTUnwrap(views.compactMap { $0 as? Detail }.first)
        let deadline = ContinuousClock.now + .seconds(3)
        browser.openURL(album)
        while grid.numberOfItems(inSection: 0) != 3, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        browser.openURL(photo)
        XCTAssertFalse(detail.isHidden)
        while !detail.isHidden || grid.numberOfItems(inSection: 0) != 3, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(detail.isHidden)
        XCTAssertEqual(grid.numberOfItems(inSection: 0), 3)
    }
}
