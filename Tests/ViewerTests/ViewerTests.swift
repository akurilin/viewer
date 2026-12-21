import XCTest
import AppKit
@testable import Viewer

final class ViewerTests: XCTestCase {
    func testScrubbingRequiresPressInBottomFifth() {
        let bounds = CGRect(x: 0, y: 0, width: 200, height: 200)
        var scrub = Scrub()
        scrub.move(CGPoint(x: 100, y: 41), in: bounds)
        XCTAssertNil(scrub.target)
        XCTAssertFalse(scrub.press())
        scrub.move(CGPoint(x: 100, y: 40), in: bounds)
        XCTAssertEqual(scrub.target, 0.5)
        XCTAssertNil(scrub.takeSeek(duration: 30))
        XCTAssertTrue(scrub.press())
        XCTAssertNil(scrub.takeSeek(duration: .nan))
        XCTAssertEqual(scrub.takeSeek(duration: 30), 15)
        scrub.release()
        scrub.move(CGPoint(x: 160, y: 12), in: bounds)
        XCTAssertNil(scrub.takeSeek(duration: 30))
    }

    func testScrubTracksLatestDragAndClampsBothEnds() throws {
        let bounds = CGRect(x: 0, y: 0, width: 90, height: 90)
        var scrub = Scrub()
        scrub.move(CGPoint(x: 20, y: 5), in: bounds)
        XCTAssertTrue(scrub.press())
        scrub.move(CGPoint(x: 60, y: 80), in: bounds)
        scrub.move(CGPoint(x: 115, y: 110), in: bounds)
        let end = try XCTUnwrap(scrub.takeSeek(duration: 10))
        XCTAssertGreaterThan(end, 9.95)
        XCTAssertLessThan(end, 10)
        scrub.move(CGPoint(x: -5, y: -5), in: bounds)
        scrub.release()
        XCTAssertEqual(scrub.takeSeek(duration: 10), 0)
        XCTAssertNil(scrub.takeSeek(duration: 10))
    }

    func testFolderJumpPaths() {
        let current = URL(fileURLWithPath: "/Media/Photos", isDirectory: true)
        func path(_ input: String) -> String? {
            FolderPicker.destination(input, from: current)?.path
        }
        XCTAssertNil(path(""))
        XCTAssertEqual(path("/Volumes/Trip Photos\n"), "/Volumes/Trip Photos")
        XCTAssertEqual(path("file:///Volumes/Trip%20Photos/"), "/Volumes/Trip Photos")
        XCTAssertEqual(path("~/Pictures"), FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures").path)
        XCTAssertEqual(path("../Clips"), "/Media/Clips")
        XCTAssertEqual(path("Travel"), "/Media/Photos/Travel")
    }

    func testFolderScanIsShallowAndSkipsHiddenAndUnrelatedFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let manager = FileManager.default
        defer { try? manager.removeItem(at: root) }
        try manager.createDirectory(at: root.appendingPathComponent("Album"), withIntermediateDirectories: true)
        for path in ["Still.JPG", "Clip.mp4", ".hidden.png", "notes.txt", "Album/Other.tiff"] {
            try Data().write(to: root.appendingPathComponent(path))
        }
        let folder = try Folder.scan(root)
        XCTAssertEqual(folder.directories.map(\.lastPathComponent), ["Album"])
        XCTAssertEqual(folder.files.map(\.name).sorted(), ["Clip.mp4", "Still.JPG"])
        XCTAssertEqual(folder.files.first { $0.name == "Clip.mp4" }?.kind, .video)
    }

    func testFilteringAndNaturalOrder() {
        let files = ["Photo 10.jpg", "Photo 2.jpg", "Clip.mov"].enumerated().map { index, name in
            Media(url: URL(fileURLWithPath: name), kind: name.hasSuffix("jpg") ? .image : .video,
                  size: index, modified: Date(timeIntervalSince1970: Double(index)), created: .distantPast)
        }
        var options = DisplayOptions(kind: .image)
        XCTAssertEqual(options.apply(to: files).map(\.name), ["Photo 2.jpg", "Photo 10.jpg"])
        options.descending = true
        XCTAssertEqual(options.apply(to: files).map(\.name), ["Photo 10.jpg", "Photo 2.jpg"])
        options.kind = nil
        for order in [Ordering.size, .modified] {
            options.order = order
            XCTAssertEqual(options.apply(to: files).map(\.size), [2, 1, 0])
        }
    }

    func testNavigationBranchesAndReload() {
        var navigation = Navigation()
        let a = URL(fileURLWithPath: "/A")
        let b = URL(fileURLWithPath: "/B")
        let c = URL(fileURLWithPath: "/C")
        navigation.visit(a, via: .open)
        navigation.visit(b, via: .open)
        navigation.visit(a, via: .back)
        navigation.visit(a, via: .reload)
        XCTAssertEqual(navigation.forward, [b])
        navigation.visit(c, via: .open)
        XCTAssertEqual(navigation.back, [a])
        XCTAssertTrue(navigation.forward.isEmpty)
    }

    func testLayoutBoundsWorkToVisibleRows() {
        let metrics = GridMetrics(width: 950, target: 192, count: 100_003)
        XCTAssertEqual(metrics.columns, 5)
        let viewport = CGRect(x: 0, y: metrics.height / 2, width: 950, height: 800)
        let indices = metrics.indices(viewport)
        XCTAssertLessThanOrEqual(indices.count, 30)
        XCTAssertTrue(indices.allSatisfy { metrics.frame($0).intersects(viewport) })
        let end = CGRect(x: 0, y: metrics.height - 100, width: 950, height: 500)
        XCTAssertEqual(metrics.indices(end).last, metrics.count - 1)
        XCTAssertTrue(metrics.indices(end.offsetBy(dx: 0, dy: 800)).isEmpty)
    }

    func testThumbnailScalingAndCorruptFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 600,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        try bitmap.representation(using: .png, properties: [:])?.write(to: url)
        let image = try XCTUnwrap(Preview.photo(url, limit: 200))
        XCTAssertEqual(image.width, 200)
        XCTAssertEqual(image.height, 100)
        try Data("broken".utf8).write(to: url)
        XCTAssertNil(Preview.photo(url, limit: 200))
    }

    @MainActor
    func testThumbnailReuseAndInvalidation() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: url) }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 800, pixelsHigh: 400,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        try bitmap.representation(using: .png, properties: [:])?.write(to: url)
        let queue = Thumbnails()
        let file = Media(url: url, kind: .image, size: 500, modified: .distantPast, created: .distantPast)
        let limit = Thumbnails.pixelLimit(side: 180, scale: 2)
        let result: Viewer.Preview = await withCheckedContinuation { continuation in
            _ = queue.request(file, limit: limit) { continuation.resume(returning: $0) }
        }
        XCTAssertEqual(result.image?.width, 512)
        queue.cancelAll()
        XCTAssertNotNil(queue.cached(file, limit: Thumbnails.pixelLimit(side: 90, scale: 2)))
        XCTAssertNil(queue.cached(file, limit: Thumbnails.pixelLimit(side: 320, scale: 2)))
        let edited = Media(url: url, kind: .image, size: 500, modified: Date(), created: .distantPast)
        XCTAssertNil(queue.cached(edited))
    }

    func testCompactFileSizes() {
        XCTAssertEqual(Preview.sizeText(0), "0 B")
        XCTAssertEqual(Preview.sizeText(999), "999 B")
        XCTAssertEqual(Preview.sizeText(1_000), "1 KB")
        XCTAssertEqual(Preview.sizeText(999_500), "1 MB")
        XCTAssertEqual(Preview.sizeText(4_268_000), "\(4.3.formatted()) MB")
        XCTAssertEqual(Preview.sizeText(125_680_000), "126 MB")
        XCTAssertEqual(Preview.sizeText(2_000_000_000), "2 GB")
    }

    @MainActor
    func testSizeBadgeLayoutAndReuse() throws {
        _ = NSApplication.shared
        let tile = Tile()
        let queue = Thumbnails()
        let video = Media(url: URL(fileURLWithPath: "Clip.mov"), kind: .video, size: 125_000_000,
                          modified: .distantPast, created: .distantPast)
        tile.bind(video, queue: queue)
        let badges = tile.picture.subviews.compactMap { $0 as? NSTextField }
        let size = try XCTUnwrap(badges.first { $0.stringValue == "125 MB" })
        let duration = try XCTUnwrap(badges.first { $0 !== size })
        duration.stringValue = "▶ 12:02:03"
        tile.isSelected = true
        for side: CGFloat in [78, 84, GridLayout.defaultSize] {
            tile.view.frame = CGRect(x: 0, y: 0, width: side, height: side)
            tile.viewDidLayout()
            XCTAssertTrue(tile.picture.bounds.contains(size.frame))
            XCTAssertTrue(tile.picture.bounds.contains(duration.frame), "\(duration.frame) in \(tile.picture.bounds)")
            XCTAssertGreaterThanOrEqual(duration.frame.width, duration.intrinsicContentSize.width)
            XCTAssertFalse(size.frame.intersects(duration.frame))
            XCTAssertEqual(tile.picture.bounds.maxX - size.frame.maxX, size.frame.minY)
        }
        tile.prepareForReuse()
        let photo = Media(url: URL(fileURLWithPath: "Still.png"), kind: .image, size: 853_000,
                          modified: .distantPast, created: .distantPast)
        tile.bind(photo, queue: queue)
        XCTAssertEqual(size.stringValue, "853 KB")
        XCTAssertTrue(duration.isHidden)
    }

    func testVideoBadges() {
        XCTAssertEqual(Preview.clockText(65.4), "1:05")
        XCTAssertEqual(Preview.clockText(3723), "1:02:03")
    }
}
