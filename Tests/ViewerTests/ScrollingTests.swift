import AppKit
import XCTest
@testable import Viewer

@MainActor
private final class SampleItems: NSObject, NSCollectionViewDataSource {
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        811
    }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        collectionView.makeItem(withIdentifier: Tile.reuseID, for: indexPath)
    }
}

final class ScrollingTests: XCTestCase {
    @MainActor
    func testGridPopulatesNewRowsAfterScrollingBeyondInitialViewport() {
        // Attaching to a window registers both AppKit and preview observers.
        // Keep it offscreen and use empty tiles to isolate layout from decoding.
        _ = NSApplication.shared
        let viewport = CGRect(x: 0, y: 0, width: 1280, height: 978)
        let window = NSWindow(contentRect: viewport, styleMask: .borderless, backing: .buffered, defer: false)
        let scroll = NSScrollView(frame: viewport)
        let grid = MediaGrid()
        let source = SampleItems()
        let layout = GridLayout()
        grid.collectionViewLayout = layout
        grid.register(Tile.self, forItemWithIdentifier: Tile.reuseID)
        grid.dataSource = source
        grid.autoresizingMask = [.width]
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        window.contentView = scroll
        defer {
            window.contentView = nil
            withExtendedLifetime(source) {}
        }
        grid.reloadData()
        scroll.layoutSubtreeIfNeeded()

        // Move beyond the first screen, jump to the last row, then scroll back.
        for fraction: CGFloat in [0, 0.06, 0.12, 0.5, 1, 0.25, 0] {
            let offset = (grid.bounds.height - scroll.contentSize.height) * fraction
            scroll.contentView.scroll(to: CGPoint(x: 0, y: offset))
            scroll.reflectScrolledClipView(scroll.contentView)
            scroll.layoutSubtreeIfNeeded()

            let visible = grid.visibleRect
            let expected = layout.metrics.indices(visible).filter { layout.metrics.frame($0).intersects(visible) }
            let actual = grid.visibleItems().filter { $0.view.frame.intersects(visible) }
                .compactMap { grid.indexPath(for: $0)?.item }.sorted()
            XCTAssertFalse(expected.isEmpty)
            XCTAssertEqual(actual, expected, "Missing grid cells at scroll fraction \(fraction)")
        }
    }
}
