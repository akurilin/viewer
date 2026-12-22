import AppKit
import AVKit
import XCTest
@testable import Viewer

/// The core scenarios, driven through the real browser against a temporary folder.
/// The window is never ordered on screen. See AGENTS.md before adding to these.
@MainActor
final class EndToEndTests: XCTestCase {
    private var root: URL!
    private var browser: Browser!
    private var window: NSWindow!
    private var defaults: UserDefaults!
    private let suite = "ViewerTests-\(UUID())"

    override func setUp() async throws {
        _ = NSApplication.shared
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Never touch the preferences of the real app.
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        launch()
    }

    override func tearDown() async throws {
        window.contentViewController = nil
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
    }

    func testBrowseAFolder() async throws {
        for index in 1...100 { try writePhoto("Photo \(index).png") }
        browser.openURL(root)
        try await waitFor("thumbnails") { self.count == 100 && self.tile(0)?.picture.layer?.contents != nil }
        XCTAssertEqual(tile(0)?.file?.name, "Photo 1.png")

        grid.scroll(CGPoint(x: 0, y: grid.bounds.height))
        grid.layoutSubtreeIfNeeded()
        XCTAssertEqual(tile(99)?.file?.name, "Photo 100.png")

        // The grid follows changes made in Finder.
        try writePhoto("Photo 101.png")
        try await waitFor("new file") { self.count == 101 }
    }

    func testBrowseParentAndFolderHistory() async throws {
        let child = root.appendingPathComponent("Trip", isDirectory: true)
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        try writePhoto("Home.png")
        try writePhoto("Trip/Beach.png")
        browser.openURL(child)
        try await waitFor("child folder") { self.tile(0)?.file?.name == "Beach.png" }

        // Double-click the first entry under Subfolders in the hidden window.
        let sidebar = try XCTUnwrap(browser.view.subviews.compactMap { $0 as? Sidebar }.first)
        let table = try XCTUnwrap(sidebar.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSTableView }.first)
        let titles = (0..<table.numberOfRows).map { row in
            table.view(atColumn: 0, row: row, makeIfNecessary: true)?.subviews.compactMap { ($0 as? NSTextField)?.stringValue }.first
        }
        let row = try XCTUnwrap(titles.firstIndex(of: "Subfolders")) + 1
        XCTAssertEqual(titles[row], "..")
        let rect = table.rect(ofRow: row)
        let point = table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        func click(_ type: NSEvent.EventType) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: 0))
        }
        NSApp.postEvent(try click(.leftMouseUp), atStart: true)
        table.mouseDown(with: try click(.leftMouseDown))
        try await waitFor("parent folder") { self.tile(0)?.file?.name == "Home.png" }

        func pressMouseButton(_ number: UInt32) throws {
            let button = try XCTUnwrap(CGMouseButton(rawValue: number - 1))
            let event = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .otherMouseDown,
                                              mouseCursorPosition: .zero, mouseButton: button))
            XCTAssertTrue(browser.handleInput(try XCTUnwrap(NSEvent(cgEvent: event))))
        }
        try pressMouseButton(4)
        try await waitFor("back to child") { self.tile(0)?.file?.name == "Beach.png" }
        try pressMouseButton(5)
        try await waitFor("forward to parent") { self.tile(0)?.file?.name == "Home.png" }
    }

    func testGoToFolderWithSuggestions() async throws {
        for name in ["Paris", "Park/Walks", "Rome"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        try writePhoto("Park/Walks/Tree.png")

        // Drive the sheet's field editor in the hidden window, then open its choice in the browser.
        let picker = FolderPicker(at: root, mode: .jump) { self.browser.openURL($0) }
        window.contentViewController = picker
        picker.focusPath()
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        let table = try XCTUnwrap(picker.view.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? NSTableView }.first)
        editor.insertText("pa", replacementRange: editor.selectedRange())
        try await waitFor("matching folders") { table.numberOfRows == 2 }
        XCTAssertEqual(table.selectedRow, 0)
        editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
        editor.doCommand(by: #selector(NSResponder.insertTab(_:)))
        XCTAssertEqual(editor.string, "Park/")
        editor.insertText("wa", replacementRange: editor.selectedRange())
        try await waitFor("nested suggestion") { table.numberOfRows == 1 && table.selectedRow == 0 }
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        window.contentViewController = browser
        try await waitFor("chosen folder") { self.tile(0)?.file?.name == "Tree.png" }
    }

    func testOpenAPhotoAndStepToTheNext() async throws {
        for index in 1...3 { try writePhoto("Photo \(index).png", width: 100 * index) }
        browser.openURL(root.appendingPathComponent("Photo 1.png"))
        XCTAssertFalse(detail.isHidden)
        XCTAssertEqual(count, 0, "Opening a photo should leave the grid untouched until its folder is ready.")
        let photo = try XCTUnwrap(detail.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? ZoomPhoto }.first)
        try await waitFor("photo and its folder") { photo.imageSize?.width == 100 && self.count == 3 }

        // Review dimensions as we step, then open the same shot in a fresh browser.
        let info = try XCTUnwrap(detail.subviews.compactMap { $0 as? PhotoInfo }.first)
        try press("i")
        try await waitFor("photo info") { !info.isHidden }
        try press("\u{F703}") // Right arrow
        try await waitFor("next photo and its dimensions") {
            photo.imageSize?.width == 200 && info.subviews.contains {
                ($0 as? NSTextField)?.stringValue.contains("200 × 48") == true
            }
        }
        try press("\u{1B}") // Escape
        XCTAssertTrue(detail.isHidden)
        XCTAssertEqual(grid.selectionIndexPaths.first?.item, 1)
        XCTAssertTrue(info.isHidden)

        launch()
        browser.openURL(root.appendingPathComponent("Photo 2.png"))
        let restored = try XCTUnwrap(detail.subviews.compactMap { $0 as? PhotoInfo }.first)
        try await waitFor("remembered photo info") { !restored.isHidden }
        try press("i")
        XCTAssertTrue(restored.isHidden)
    }

    func testPlayAVideoFullSizeAndOnHover() async throws {
        let url = root.appendingPathComponent("Clip.mov")
        try await writeClip(to: url)
        browser.openURL(root)
        try await waitFor("video thumbnail") { self.tile(0)?.picture.layer?.contents != nil }

        let hover = VideoPreview(url: url, in: try XCTUnwrap(tile(0)).picture)
        let layer = try XCTUnwrap(hover.layer?.sublayers?.compactMap { $0 as? AVPlayerLayer }.first)
        try await waitFor("hover playback") { (layer.player?.currentTime().seconds ?? 0) > 0 }
        XCTAssertEqual(layer.player?.isMuted, true)
        hover.stop()

        grid.show?(0)
        let player = try XCTUnwrap(detail.subviews.compactMap { ($0 as? AVPlayerView)?.player }.first)
        try await waitFor("full-size playback") { player.currentTime().seconds > 0 }
        try press(" ")
        XCTAssertEqual(player.rate, 0)
    }

    func testMoveGridSelectionToAnotherFolder() async throws {
        let destination = root.appendingPathComponent("Picks", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        let picks = ["Photo 2.png", "Photo 3.png"]
        for name in picks { try writePhoto(name) }
        browser.openURL(root)
        try await waitFor("photos") { self.count == picks.count }
        grid.selectAll(nil)

        // A new file sorts ahead of the selection before we start dragging.
        try writePhoto("Photo 1.png")
        try await waitFor("new photo") { self.count == 3 }

        // Stand in for Finder and move the files supplied by the grid's drag writers.
        let urls = try grid.selectionIndexPaths.map { path in
            let writer = try XCTUnwrap(grid.delegate?.collectionView?(grid, pasteboardWriterForItemAt: path))
            let string = try XCTUnwrap(writer.pasteboardPropertyList(forType: .fileURL) as? String)
            return try XCTUnwrap(URL(string: string))
        }
        XCTAssertEqual(urls.map(\.lastPathComponent).sorted(), picks)
        for url in urls {
            try FileManager.default.moveItem(at: url, to: destination.appendingPathComponent(url.lastPathComponent))
        }
        try await waitFor("moved selection") { self.count == 1 }
        XCTAssertEqual(tile(0)?.file?.name, "Photo 1.png")
    }

    func testMoveToTrashAndUndo() async throws {
        let total = 8
        for index in 1...total { try writePhoto("Viewer-test-\(index)-\(suite).png") }
        browser.openURL(root)
        try await waitFor("thumbnails") { self.count == total }

        // Start in the second row and extend backwards across the row boundary.
        grid.mouseDown(with: try gridEvent(.leftMouseDown, at: 6))
        grid.mouseUp(with: try gridEvent(.leftMouseUp, at: 6))
        grid.mouseDown(with: try gridEvent(.leftMouseDown, at: 1, modifiers: .shift))
        grid.mouseUp(with: try gridEvent(.leftMouseUp, at: 1, modifiers: .shift))
        let range = 1...6
        XCTAssertEqual(grid.selectionIndexes, IndexSet(integersIn: range))
        let urls = try range.map { try XCTUnwrap(tile($0)?.file?.url) }
        let menu = try XCTUnwrap(grid.menu(for: gridEvent(.rightMouseDown, at: 3)))
        menu.performActionForItem(at: 0)
        try await waitFor("group removal") { self.count == total - range.count }
        XCTAssertTrue(urls.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })

        // Trash the remaining two by keyboard. Each Undo should restore one group.
        grid.selectAll(nil)
        try press("\u{7F}", .command)
        try await waitFor("trash all") { self.count == 0 }
        browser.undoTrash(nil)
        try await waitFor("undo keyboard action") { self.count == total - range.count }
        browser.undoTrash(nil)
        try await waitFor("undo context menu action") { self.count == total }
        XCTAssertTrue(urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }

    func testIncludeSubfolders() async throws {
        let nested = root.appendingPathComponent("Italy/Rome", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try writePhoto("Photo 1.png")
        try writePhoto("Italy/Photo 2.png")
        try writePhoto("Italy/Rome/Photo 3.png")
        browser.openURL(root)
        try await waitFor("one folder") { self.count == 1 }

        browser.toggleSubfolders(nil)
        try await waitFor("all folders") { self.count == 3 }
        // Hover over the nested photo to see both its name and the folder it came from.
        grid.mouseMoved(with: try gridEvent(.mouseMoved, at: 2))
        try await waitFor("file details") { self.browser.view.subviews.contains { $0 is FileTip } }
        let tip = try XCTUnwrap(browser.view.subviews.first { $0 is FileTip })
        let fields = tip.subviews.compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertTrue(fields.contains("Photo 3.png"))
        XCTAssertTrue(fields.contains("Italy/Rome"))

        try writePhoto("Italy/Rome/Photo 4.png")
        try await waitFor("new file in a subfolder") { self.count == 4 }

        let menu = try XCTUnwrap(grid.menu(for: gridEvent(.rightMouseDown, at: 3)))
        let go = try XCTUnwrap(menu.item(withTitle: "Go to Folder"))
        menu.performActionForItem(at: menu.index(of: go))
        try await waitFor("Rome") { self.count == 2 && self.grid.selectionIndexes == [1] }
        XCTAssertEqual(tile(1)?.file?.name, "Photo 4.png")
        browser.navigate(.back)
        try await waitFor("original folder") { self.count == 4 }

        browser.toggleSubfolders(nil)
        try await waitFor("one folder again") { self.count == 1 }
    }

    func testStarterFolderOpensAtLaunch() async throws {
        try writePhoto("Photo.png")
        browser.openURL(root)
        try await waitFor("folder") { self.count == 1 }
        browser.starterMenu().performActionForItem(at: 0) // Make this my starter folder

        launch()
        browser.openStarterFolder()
        try await waitFor("starter folder") { self.count == 1 }

        browser.starterMenu().performActionForItem(at: 0) // Remove starter folder
        XCTAssertNil(StarterFolder(defaults: defaults).url)
    }

    // MARK: - Helpers

    private var grid: MediaGrid { browser.view.subviews.compactMap { ($0 as? NSScrollView)?.documentView as? MediaGrid }.first! }
    private var detail: Detail { browser.view.subviews.compactMap { $0 as? Detail }.first! }
    private var count: Int { grid.numberOfItems(inSection: 0) }
    private func tile(_ index: Int) -> Tile? { grid.item(at: IndexPath(item: index, section: 0)) as? Tile }

    private func gridEvent(_ type: NSEvent.EventType, at index: Int, modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        let view = try XCTUnwrap(tile(index)?.view)
        let center = NSPoint(x: view.bounds.midX, y: view.bounds.midY)
        return try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(center, to: nil),
            modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: type == .mouseMoved ? 0 : 1, pressure: 0))
    }

    private func launch() {
        let size = NSSize(width: 1050, height: 700)
        browser = Browser(starter: StarterFolder(defaults: defaults))
        window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = browser
        window.setContentSize(size)
    }

    private func press(_ key: String, _ modifiers: NSEvent.ModifierFlags = []) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
            isARepeat: false, keyCode: 0))
        XCTAssertTrue(browser.handleInput(event))
    }

    private func waitFor(_ description: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition() {
            guard ContinuousClock.now < deadline else { return XCTFail("Timed out waiting for \(description)") }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func writePhoto(_ name: String, width: Int = 64) throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: 48,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: root.appendingPathComponent(name))
    }

    // Generate a short silent movie, so no fixtures or external tools are needed.
    private func writeClip(to url: URL) async throws {
        let side = 64
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: side, AVVideoHeightKey: side
        ])
        let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: side, kCVPixelBufferHeightKey as String: side
        ])
        writer.add(input)
        XCTAssertTrue(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let pool = try XCTUnwrap(frames.pixelBufferPool)
        for index in 0..<2 {
            var buffer: CVPixelBuffer?
            XCTAssertEqual(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer), kCVReturnSuccess)
            XCTAssertTrue(frames.append(try XCTUnwrap(buffer), withPresentationTime: CMTime(value: Int64(index), timescale: 4)))
        }
        writer.endSession(atSourceTime: CMTime(value: 1, timescale: 2))
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }
}
