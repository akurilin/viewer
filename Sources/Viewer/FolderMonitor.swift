import CoreServices
import Foundation

// Watch for added, removed and renamed entries. Subscribe before the initial scan so
// changes during a large folder's first load are buffered for the next scan.
//
//     one folder ── file descriptor ─┐
//                                    ├─→ changes ─→ pause ─→ scan ─→ update
//     whole tree ── FSEvents ────────┘
final class FolderMonitor {
    private let url: URL
    private let recursive: Bool
    private let changes: AsyncStream<Void>
    private let stop: () -> Void
    private var worker: Task<Void, Never>?
    private static let batchInterval: Duration = .milliseconds(50)
    // Rest four times as long as the last scan took, so a busy tree uses little CPU.
    private static let restRatio = 4

    init?(_ url: URL, recursive: Bool = false) {
        self.url = url
        self.recursive = recursive
        let (stream, events) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        changes = stream
        let watch = recursive ? Self.watchTree(url) { events.yield(()) } : Self.watchEntries(url) { events.yield(()) }
        guard let watch else { return nil }
        stop = {
            watch()
            events.finish()
        }
    }

    func start(_ update: @escaping @MainActor (Folder) -> Void) {
        // Bound work during a batch copy to one scan plus one pending notification.
        worker = Task.detached(priority: .userInitiated) { [changes, url, recursive] in
            var pause = Self.batchInterval
            for await _ in changes {
                do { try await Task.sleep(for: pause) } catch { return }
                let started = ContinuousClock.now
                guard let folder = try? Folder.scan(url, recursive: recursive), !Task.isCancelled else { continue }
                pause = max(Self.batchInterval, (ContinuousClock.now - started) * Self.restRatio)
                await update(folder)
            }
        }
    }

    deinit {
        worker?.cancel()
        stop()
    }

    // Both return a closure that stops watching.
    private static func watchEntries(_ url: URL, changed: @escaping () -> Void) -> (() -> Void)? {
        let descriptor = open(url.path, O_EVTONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .link], queue: .global(qos: .userInitiated)
        )
        source.setEventHandler(handler: changed)
        source.setCancelHandler { close(descriptor) }
        source.activate()
        return { source.cancel() }
    }

    private static func watchTree(_ url: URL, changed: @escaping () -> Void) -> (() -> Void)? {
        // FSEvents reports real paths, such as /private/var for /var.
        guard let resolved = realpath(url.path, nil) else { return nil }
        defer { free(resolved) }
        let watcher = TreeWatcher(root: String(cString: resolved), changed: changed)
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passRetained(watcher).toOpaque(), retain: nil,
                                           release: { Unmanaged<TreeWatcher>.fromOpaque($0!).release() }, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, paths, _, _ in
            let folders = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
            Unmanaged<TreeWatcher>.fromOpaque(info!).takeUnretainedValue().received(folders)
        }
        let latency = 0.1
        let flags = kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer
        guard let stream = FSEventStreamCreate(nil, callback, &context, [watcher.root] as CFArray,
                                               FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency,
                                               FSEventStreamCreateFlags(flags)) else { return nil }
        FSEventStreamSetDispatchQueue(stream, DispatchQueue(label: "Viewer.FolderMonitor", qos: .userInitiated))
        FSEventStreamStart(stream)
        return {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}

private final class TreeWatcher {
    let root: String
    private let changed: () -> Void

    init(root: String, changed: @escaping () -> Void) {
        self.root = root
        self.changed = changed
    }

    func received(_ folders: [String]) {
        if folders.contains(where: isListed) { changed() }
    }

    // Apps write to ~/Library constantly. Ignore folders that a scan skips, or watching
    // the home folder would never stop rescanning it.
    private func isListed(_ folder: String) -> Bool {
        var url = URL(fileURLWithPath: root, isDirectory: true)
        for name in folder.dropFirst(root.count).split(separator: "/") {
            url.appendPathComponent(String(name), isDirectory: true)
            let info = try? url.resourceValues(forKeys: [.isHiddenKey, .isPackageKey])
            if info?.isHidden == true || info?.isPackage == true { return false }
        }
        return true
    }
}
