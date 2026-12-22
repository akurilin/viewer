import AppKit
import IOSurface

// A fixed viewport keeps thumbnail and fit-size decode work constant across displays.
private final class BenchmarkWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 2 }
}

@main
@MainActor
struct Benchmark {
    static let columns = 5
    static let rows = 3
    static let steps = 120
    static let stepsPerRow = 4
    static let frameInterval = 1.0 / 60
    static let hitchMS = 50.0
    static let timeout = 15.0
    enum Failure: Error { case views, timeout(String), input, wrongPhoto(Int) }

    static func main() throws {
        let args = CommandLine.arguments
        let folder = URL(fileURLWithPath: args[1], isDirectory: true)
        if args.count == 3 {
            try Album.generate(in: folder, source: URL(fileURLWithPath: args[2]))
            return
        }
        NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical],
                                                           reason: "Measure local Viewer performance")
        defer { ProcessInfo.processInfo.endActivity(activity) }
        let result: [String: Any]
        do { result = try run(folder) }
        catch {
            FileHandle.standardError.write(Data("Benchmark failed: \(error)\n".utf8))
            exit(EXIT_FAILURE)
        }
        FileHandle.standardOutput.write(try JSONSerialization.data(withJSONObject: result))
    }

    static func run(_ folder: URL) throws -> [String: Any] {
        // Leave room for exactly three full rows with the standard macOS scroller.
        let size = NSSize(width: 1188, height: 645)
        let window = BenchmarkWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless,
                                     backing: .buffered, defer: false)
        let browser = Browser()
        window.contentViewController = browser
        window.setContentSize(size)
        defer { window.contentViewController = nil }
        guard let grid = browser.view.subviews.compactMap({ ($0 as? NSScrollView)?.documentView as? MediaGrid }).first,
              let layout = grid.collectionViewLayout as? GridLayout,
              let detail = browser.view.subviews.compactMap({ $0 as? Detail }).first,
              let photo = detail.subviews.compactMap({ ($0 as? NSScrollView)?.documentView as? ZoomPhoto }).first
        else { throw Failure.views }
        grid.enclosingScrollView?.scrollerStyle = .legacy
        let names = (0..<Album.count).map(Album.name)

        // Check the actual tiles at the destination, not the queue or a stale viewport.
        func filled(first: Int) -> Bool {
            guard grid.numberOfItems(inSection: 0) == Album.count else { return false }
            for index in first..<(first + rows * columns) {
                guard let tile = grid.item(at: IndexPath(item: index, section: 0)) as? Tile,
                      tile.picture.layer?.contents != nil, tile.file?.name == names[index] else { return false }
            }
            return true
        }

        func key(_ value: String) throws {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: value, charactersIgnoringModifiers: value,
                isARepeat: false, keyCode: 0), browser.handleInput(event) else { throw Failure.input }
        }

        // All burst shots are at least 3024 px on the short side. A thumbnail cannot satisfy this.
        func photoReady(_ index: Int, from start: Double) throws -> Double {
            let time = try elapsed(from: start, waitingFor: "photo \(index)") {
                (photo.imageSize?.width ?? 0) >= CGFloat(Album.firstHeight) && photo.layer?.contents != nil
            }
            guard detail.file?.name == names[index] else { throw Failure.wrongPhoto(index) }
            return time
        }

        var result = [String: Any]()
        result["tiles"] = rows * columns
        result["album_count"] = Album.count
        result["scroll_steps"] = steps
        result["hitch_ms"] = hitchMS
        result["row_checks"] = steps / stepsPerRow
        var start = CACurrentMediaTime()
        browser.openURL(folder)
        result["folder"] = try elapsed(from: start, waitingFor: "first grid") { filled(first: 0) }

        start = CACurrentMediaTime()
        grid.show?(0)
        result["open"] = try photoReady(0, from: start)
        start = CACurrentMediaTime()
        try key("z")
        result["zoom"] = try elapsed(from: start, waitingFor: "original pixels") {
            (photo.layer?.contents as? IOSurface)?.width == Album.firstWidth
        }
        try key("z")

        // No arbitrary prefetch sleep. Step as soon as the previous image is ready,
        // then retrace the same burst to measure the cached path separately.
        for direction in [1, -1] {
            var times = [Double]()
            for step in 1..<Album.burst {
                let index = direction > 0 ? step : Album.burst - 1 - step
                start = CACurrentMediaTime()
                try key(direction > 0 ? "\u{F703}" : "\u{F702}")
                times.append(try photoReady(index, from: start))
            }
            // Keep each keystroke for published averages and the median for regression checks.
            let metric = direction > 0 ? "next" : "revisit"
            result[metric + "_steps"] = times
            result[metric] = times.sorted()[times.count / 2]
        }
        try key("\u{1b}")

        // Include thumbnail callbacks between scroll inputs. Keep every offset, even
        // after a stall, and never catch up by dispatching several inputs at once.
        guard layout.metrics.columns == columns else { throw Failure.views }
        let pitch = layout.metrics.pitch
        var intervals = [Double]()
        var incomplete = 0
        for step in 1...steps {
            start = CACurrentMediaTime()
            grid.scroll(CGPoint(x: 0, y: CGFloat(step) * pitch / CGFloat(stepsPerRow)))
            grid.layoutSubtreeIfNeeded()
            CATransaction.flush()
            let remaining = frameInterval - (CACurrentMediaTime() - start)
            RunLoop.main.run(until: Date().addingTimeInterval(max(0.0001, remaining)))
            // Smooth scrolling through blank tiles is still a poor browsing experience.
            if step.isMultiple(of: stepsPerRow), !filled(first: step / stepsPerRow * columns) {
                incomplete += 1
            }
            intervals.append((CACurrentMediaTime() - start) * 1000)
        }
        let end = steps / stepsPerRow * columns
        _ = try elapsed(from: start, waitingFor: "last grid") { filled(first: end) }
        result["incomplete"] = Double(incomplete)
        result["scroll_p95"] = intervals.sorted()[Int(ceil(Double(steps) * 0.95)) - 1]
        result["scroll_max"] = intervals.max()
        result["hitches"] = Double(intervals.filter { $0 > hitchMS }.count)

        // A scrollbar jump must fill an entirely unseen screen of thumbnails.
        let jump = Album.count / 2
        start = CACurrentMediaTime()
        grid.scroll(CGPoint(x: 0, y: CGFloat(jump / columns) * pitch))
        grid.layoutSubtreeIfNeeded()
        result["jump"] = try elapsed(from: start, waitingFor: "scrollbar jump") { filled(first: jump) }

        // Finder-style direct open, well outside any visited viewport.
        let direct = folder.appendingPathComponent(names[Album.direct])
        start = CACurrentMediaTime()
        browser.openURL(direct)
        result["direct"] = try photoReady(Album.direct, from: start)
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        result["peak_rss"] = Double(usage.ru_maxrss) / (1024 * 1024)
        result["low_power"] = ProcessInfo.processInfo.isLowPowerModeEnabled ? 1 : 0
        result["thermal"] = Double(ProcessInfo.processInfo.thermalState.rawValue)
        return result
    }

    static func elapsed(from start: Double, waitingFor label: String, until ready: () -> Bool) throws -> Double {
        while !ready() {
            guard CACurrentMediaTime() - start < timeout else { throw Failure.timeout(label) }
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        }
        CATransaction.flush()
        return (CACurrentMediaTime() - start) * 1000
    }
}
