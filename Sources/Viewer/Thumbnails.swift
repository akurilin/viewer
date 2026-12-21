import AppKit
import AVFoundation
import ImageIO

struct Preview {
    let image: CGImage?
    var duration: String?

    private static let sizeUnits = ["B", "KB", "MB", "GB", "TB", "PB", "EB"]
    private static let bytesPerUnit = 1_000.0

    // Use Finder's decimal units and promote a rounded 1000 KB to 1 MB.
    static func sizeText(_ bytes: Int) -> String {
        var value = Double(bytes)
        var unit = 0
        while value.rounded() >= bytesPerUnit {
            value /= bytesPerUnit
            unit += 1
        }
        let number = value < 10 ? value.formatted(.number.precision(.fractionLength(0...1))) : String(Int(value.rounded()))
        return "\(number) \(sizeUnits[unit])"
    }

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
        guard !Task.isCancelled else { return Preview(image: nil) }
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
        let file: Media
        let limit: Int
        init(_ value: Preview, file: Media, limit: Int) {
            self.value = value
            self.file = file
            self.limit = limit
        }
    }

    private struct Job {
        let id: UUID
        let file: Media
        let limit: Int
        let finish: (Preview) -> Void
    }

    private let cache = NSCache<NSURL, Box>()
    private var pending = [Job]()
    private var running = [UUID: Task<Preview, Never>]()
    private var active = [Kind: Int]()
    private let parallelism: [Kind: Int] = [.image: min(6, max(2, ProcessInfo.processInfo.activeProcessorCount / 2)), .video: 2]

    // Leave some room for cropping a landscape photo into a square. Buckets let
    // nearby slider positions reuse the same decoded image.
    nonisolated static func pixelLimit(side: CGFloat, scale: CGFloat) -> Int {
        let cropAllowance = 1.25
        let bucket = 128
        let pixels = Int(ceil(side * scale * cropAllowance))
        return min(768, max(256, (pixels + bucket - 1) / bucket * bucket))
    }

    init() {
        cache.totalCostLimit = 192 * 1024 * 1024
        cache.countLimit = 1600
    }

    func cancelAll() {
        pending.removeAll()
        running.values.forEach { $0.cancel() }
    }

    // The URL identifies a cache slot. File metadata distinguishes a new edit at that URL.
    func cached(_ file: Media, limit: Int = 0) -> Preview? {
        guard let box = cache.object(forKey: file.url as NSURL),
              box.file == file, box.limit >= limit else { return nil }
        return box.value
    }

    func cancel(_ id: UUID) {
        pending.removeAll { $0.id == id }
        running[id]?.cancel()
    }

    func request(_ file: Media, limit: Int, finish: @escaping (Preview) -> Void) -> UUID? {
        if let cached = cached(file, limit: limit) {
            finish(cached)
            return nil
        }
        let job = Job(id: UUID(), file: file, limit: limit, finish: finish)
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
            let task = Task.detached(priority: .userInitiated) { [file = job.file, limit = job.limit] in
                guard !Task.isCancelled else { return Preview(image: nil) }
                switch kind {
                case .image:
                    return Preview(image: Preview.photo(file.url, limit: limit))
                case .video:
                    return await Preview.movie(file.url, limit: limit)
                }
            }
            running[job.id] = task
            Task {
                let preview = await task.value
                running[job.id] = nil
                active[kind, default: 0] -= 1
                // ImageIO may finish after the tile scrolls away. Keep its useful work
                // for a reverse scroll, without writing into a recycled cell.
                if let image = preview.image, cached(job.file, limit: job.limit) == nil {
                    let box = Box(preview, file: job.file, limit: job.limit)
                    cache.setObject(box, forKey: job.file.url as NSURL, cost: image.bytesPerRow * image.height)
                }
                if !task.isCancelled { job.finish(preview) }
                pump(kind)
            }
        }
    }
}
