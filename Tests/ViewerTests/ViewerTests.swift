import XCTest
import AppKit
@testable import Viewer

final class ViewerTests: XCTestCase {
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

    func testVideoBadges() {
        XCTAssertEqual(Preview.clockText(65.4), "1:05")
        XCTAssertEqual(Preview.clockText(3723), "1:02:03")
    }
}
