import AppKit
import Carbon.HIToolbox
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
    private func makePNG() throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    }

    @MainActor
    func testTrashFromGridMenuAndDetail() async throws {
        _ = NSApplication.shared
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let png = try makePNG()
        let files = (0..<3).map { root.appendingPathComponent("Viewer-test-\($0)-\(UUID()).png") }
        for file in files { try png.write(to: file) }

        let browser = Browser()
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1050, height: 700),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentViewController = browser
        window.setContentSize(NSSize(width: 1050, height: 700))
        defer { window.contentViewController = nil }
        let views = browser.view.subviews
        let grid = try XCTUnwrap(views.compactMap { ($0 as? NSScrollView)?.documentView as? MediaGrid }.first)
        let detail = try XCTUnwrap(views.compactMap { $0 as? Detail }.first)
        let notice = try XCTUnwrap(views.compactMap { $0 as? TrashNotice }.first)
        let edit = NSMenu()
        edit.addItem(browser.undoTrashItem())
        func key(_ character: String, code: Int, repeatKey: Bool = false) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: character,
                charactersIgnoringModifiers: character, isARepeat: repeatKey, keyCode: UInt16(code)))
        }
        let delete = try key("\u{7f}", code: kVK_Delete)
        let undo = try key("z", code: kVK_ANSI_Z)
        browser.openURL(root)
        try await waitFor("test thumbnails") { grid.numberOfItems(inSection: 0) == 3 }
        XCTAssertFalse(browser.validateMenuItem(browser.trashItem()))
        XCTAssertFalse(browser.validateMenuItem(browser.undoTrashItem()))

        // Right-click a different thumbnail from the one currently selected.
        grid.selectionIndexPaths = [IndexPath(item: 0, section: 0)]
        let tile = try XCTUnwrap(grid.item(at: IndexPath(item: 1, section: 0)) as? Tile)
        let point = tile.view.convert(CGPoint(x: 20, y: 20), to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: point,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1))
        let menu = try XCTUnwrap(grid.menu(for: event))
        menu.performActionForItem(at: 0)
        try await waitFor("context menu deletion") { grid.numberOfItems(inSection: 0) == 2 && !notice.isHidden }
        XCTAssertFalse(manager.fileExists(atPath: files[1].path))
        XCTAssertTrue(manager.fileExists(atPath: files[0].path))
        notice.undo.performClick(nil)
        try await waitFor("popup undo") { grid.numberOfItems(inSection: 0) == 3 && notice.isHidden }
        XCTAssertEqual(try Data(contentsOf: files[1]), png)

        grid.selectionIndexPaths = [IndexPath(item: 0, section: 0)]
        XCTAssertTrue(browser.handleKey(delete))
        try await waitFor("grid deletion") { grid.numberOfItems(inSection: 0) == 2 }
        XCTAssertFalse(manager.fileExists(atPath: files[0].path))
        XCTAssertEqual(grid.selectionIndexPaths.first?.item, 0)
        XCTAssertTrue(browser.handleKey(try key("\u{7f}", code: kVK_Delete, repeatKey: true)))
        XCTAssertTrue(notice.undo.isEnabled)

        grid.show?(1)
        XCTAssertTrue(browser.handleKey(delete))
        try await waitFor("detail deletion") { grid.numberOfItems(inSection: 0) == 1 }
        XCTAssertFalse(manager.fileExists(atPath: files[2].path))
        XCTAssertFalse(detail.isHidden)
        XCTAssertFalse(detail.previous.isEnabled)
        notice.dismiss()
        XCTAssertTrue(edit.performKeyEquivalent(with: undo))
        try await waitFor("undo after popup dismissal") { grid.numberOfItems(inSection: 0) == 2 }
        XCTAssertEqual(try Data(contentsOf: files[2]), png)
        XCTAssertTrue(edit.performKeyEquivalent(with: undo))
        try await waitFor("earlier undo") { grid.numberOfItems(inSection: 0) == 3 }
        XCTAssertEqual(try Data(contentsOf: files[0]), png)
        XCTAssertFalse(browser.validateMenuItem(browser.undoTrashItem()))
    }

    func testUndoPreservesNewFileWithSameName() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let url = root.appendingPathComponent("Viewer-test-\(UUID()).mov")
        let original = Data("first".utf8)
        let replacement = Data("second".utf8)
        try original.write(to: url)
        let file = try XCTUnwrap(Folder.scan(root).files.first)
        let moved = try await TrashEntry.move(file)
        let entry = try XCTUnwrap(moved)
        try replacement.write(to: url)
        do {
            try await entry.restore()
            XCTFail("Undo overwrote a replacement")
        } catch {
            XCTAssertEqual((error as? CocoaError)?.code, .fileWriteFileExists)
        }
        XCTAssertEqual(try Data(contentsOf: url), replacement)
        try manager.moveItem(at: url, to: root.appendingPathComponent("replacement.mov"))
        try await entry.restore()
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    @MainActor
    func testLiveGridTracksDirectoryChanges() async throws {
        _ = NSApplication.shared
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let png = try makePNG()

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
