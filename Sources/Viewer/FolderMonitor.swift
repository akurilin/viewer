import Foundation

// Watch directory entries only. Subscribe before the initial scan so changes
// during a large folder's first load are buffered for the next scan.
final class FolderMonitor {
    private let url: URL
    private let source: DispatchSourceFileSystemObject
    private let changes: AsyncStream<Void>
    private var worker: Task<Void, Never>?
    private static let batchInterval: Duration = .milliseconds(50)

    init?(_ url: URL) {
        let descriptor = open(url.path, O_EVTONLY | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        self.url = url
        let (stream, events) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        changes = stream
        source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .link], queue: .global(qos: .userInitiated)
        )
        source.setEventHandler { events.yield(()) }
        source.setCancelHandler {
            close(descriptor)
            events.finish()
        }
        source.activate()
    }

    func start(_ update: @escaping @MainActor (Folder) -> Void) {
        // Bound work during a batch copy to one scan plus one pending notification.
        worker = Task.detached(priority: .userInitiated) { [changes, url] in
            for await _ in changes {
                do { try await Task.sleep(for: Self.batchInterval) } catch { return }
                guard let folder = try? Folder.scan(url), !Task.isCancelled else { continue }
                await update(folder)
            }
        }
    }

    deinit {
        worker?.cancel()
        source.cancel()
    }
}
