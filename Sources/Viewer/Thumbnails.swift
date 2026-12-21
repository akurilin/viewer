import AppKit
import AVFoundation
import ImageIO

struct Preview {
    let image: CGImage?
    var duration: String?

    static func photo(_ url: URL, limit: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        // Apply EXIF rotation and decompress off the main thread at display size.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func movie(_ url: URL, limit: Int) async -> Preview {
        let asset = AVURLAsset(url: url)
        let seconds = (try? await asset.load(.duration).seconds) ?? 0
        let time = seconds.isFinite && seconds > 0 ? seconds : 0
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: limit, height: limit)
        let position = CMTime(seconds: min(3, time * 0.15), preferredTimescale: 600)
        let frame = await withTaskCancellationHandler {
            try? await generator.image(at: position).image
        } onCancel: {
            generator.cancelAllCGImageGeneration()
        }
        if frame == nil && !Task.isCancelled { return Preview(image: ExtraFrame.read(url, limit: limit)) }
        return Preview(image: frame, duration: time > 0 ? clockText(time) : nil)
    }

    static func clockText(_ seconds: Double) -> String {
        let total = Int(seconds)
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, total / 60 % 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

@MainActor
final class Thumbnails {
    private final class Box: NSObject {
        let value: Preview
        init(_ value: Preview) { self.value = value }
    }

    private struct Job {
        let id: UUID
        let file: Media
        let finish: (Preview) -> Void
    }

    private let cache = NSCache<NSURL, Box>()
    private var pending = [Job]()
    private var running = [UUID: Task<Preview, Never>]()
    private var active = [Kind: Int]()
    private let parallelism: [Kind: Int] = [.image: min(6, max(2, ProcessInfo.processInfo.activeProcessorCount / 2)), .video: 2]
    private let pixelLimit = 640

    init() {
        cache.totalCostLimit = 192 * 1024 * 1024
        cache.countLimit = 1600
    }

    func clear() {
        pending.removeAll()
        running.values.forEach { $0.cancel() }
        cache.removeAllObjects()
    }

    func cancel(_ id: UUID) {
        pending.removeAll { $0.id == id }
        running[id]?.cancel()
    }

    func request(_ file: Media, finish: @escaping (Preview) -> Void) -> UUID? {
        if let cached = cache.object(forKey: file.url as NSURL) {
            finish(cached.value)
            return nil
        }
        let job = Job(id: UUID(), file: file, finish: finish)
        pending.append(job)
        pump(file.kind)
        return job.id
    }

    // Keep video decoding from starving photos, and drop queued work as cells leave.
    private func pump(_ kind: Kind) {
        while active[kind, default: 0] < parallelism[kind]!,
              let index = pending.firstIndex(where: { $0.file.kind == kind }) {
            let job = pending.remove(at: index)
            active[kind, default: 0] += 1
            let task = Task.detached(priority: .userInitiated) { [pixelLimit] in
                switch kind {
                case .image:
                    return Preview(image: Preview.photo(job.file.url, limit: pixelLimit))
                case .video:
                    return await Preview.movie(job.file.url, limit: pixelLimit)
                }
            }
            running[job.id] = task
            Task {
                let preview = await task.value
                running[job.id] = nil
                active[kind, default: 0] -= 1
                if !task.isCancelled {
                    let cost = preview.image.map { $0.bytesPerRow * $0.height } ?? 1
                    cache.setObject(Box(preview), forKey: job.file.url as NSURL, cost: cost)
                    job.finish(preview)
                }
                pump(kind)
            }
        }
    }
}
