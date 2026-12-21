import AppKit
import XCTest
@testable import Viewer

final class LiveFolderTests: XCTestCase {
    @MainActor
    private func waitFor(_ description: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                XCTFail("Timed out waiting for \(description)")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    @MainActor
    func testLiveGridTracksDirectoryChanges() async throws {
        _ = NSApplication.shared
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))

        // Exercise the real browser against a temporary directory, without ordering a window on screen.
        let browser = Browser()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1050, height: 700),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentViewController = browser
        window.setContentSize(NSSize(width: 1050, height: 700))
        defer { window.contentViewController = nil }
        let views = browser.view.subviews
        let grid = try XCTUnwrap(views.compactMap { ($0 as? NSScrollView)?.documentView as? MediaGrid }.first)
        let detail = try XCTUnwrap(views.compactMap { $0 as? Detail }.first)
        let empty = try XCTUnwrap(views.compactMap { $0 as? EmptyState }.first)
        func firstName() -> String? {
            (grid.item(at: IndexPath(item: 0, section: 0)) as? Tile)?.file?.name
        }
        browser.openURL(root)
        try await waitFor("initial scan") { empty.title.stringValue == "No media here" }
        let original = root.appendingPathComponent("Original.png")
        try png.write(to: original)
        try await waitFor("first thumbnail") { grid.numberOfItems(inSection: 0) == 1 && firstName() == "Original.png" }
        XCTAssertTrue(empty.isHidden)

        let renamed = root.appendingPathComponent("Renamed.png")
        try manager.moveItem(at: original, to: renamed)
        try await waitFor("rename") { firstName() == "Renamed.png" }

        grid.show?(0)
        XCTAssertFalse(detail.isHidden)
        XCTAssertFalse(detail.previous.isEnabled)
        let earlier = root.appendingPathComponent("Earlier.png")
        try png.write(to: earlier, options: .atomic)
        try await waitFor("insertion before the open item") { grid.numberOfItems(inSection: 0) == 2 }
        XCTAssertFalse(detail.isHidden)
        XCTAssertTrue(detail.previous.isEnabled)
        try manager.removeItem(at: renamed)
        try await waitFor("removal of the open item") { detail.isHidden && grid.numberOfItems(inSection: 0) == 1 }
        XCTAssertEqual(firstName(), "Earlier.png")
        try manager.removeItem(at: earlier)
        try await waitFor("empty grid") { grid.numberOfItems(inSection: 0) == 0 && !empty.isHidden }

        for index in 0..<100 { try png.write(to: root.appendingPathComponent("Photo \(index).png")) }
        try await waitFor("batch copy") { grid.numberOfItems(inSection: 0) == 100 }
        grid.scroll(CGPoint(x: 0, y: 800))
        let offset = grid.visibleRect.minY
        XCTAssertGreaterThan(offset, 0)
        grid.selectionIndexPaths = [IndexPath(item: 20, section: 0)]
        try png.write(to: earlier)
        try await waitFor("update while scrolled") { grid.numberOfItems(inSection: 0) == 101 }
        XCTAssertEqual(grid.visibleRect.minY, offset, accuracy: 1)
        XCTAssertEqual(grid.selectionIndexPaths.first?.item, 21)

        let other = root.appendingPathComponent("Another", isDirectory: true)
        try manager.createDirectory(at: other, withIntermediateDirectories: false)
        browser.openURL(other)
        try await waitFor("folder switch") { grid.numberOfItems(inSection: 0) == 0 }
        try png.write(to: renamed)
        try png.write(to: other.appendingPathComponent("New.png"))
        try await waitFor("new folder's first item") { grid.numberOfItems(inSection: 0) == 1 && firstName() == "New.png" }
    }
}
