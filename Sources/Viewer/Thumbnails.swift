import AppKit
import AVFoundation
import ImageIO

struct Preview {
    let image: CGImage?
    var duration: String?
    /// A small embedded preview, shown until the sharp one is ready.
    var interim = false

    var longSide: Int { image.map { max($0.width, $0.height) } ?? 0 }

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

    // Cameras store a preview inside the file. Reading it takes 3 ms for a HEIC that needs
    // 38 ms to decode, and RAW previews are large enough to use as they are. ImageIO
    // decodes the photo itself when there is no preview, so this never costs a second pass.
    static func quickPhoto(_ url: URL, limit: Int) -> Preview {
        let smallestShare = 0.5
        let aspectTolerance = 0.02
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return Preview(image: nil) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Double,
              let height = info[kCGImagePropertyPixelHeight] as? Double, width > 0, height > 0 else {
            return Preview(image: photo(url, limit: limit))
        }
        let preview = Preview(image: image)
        // Skip tiny EXIF previews, and those padded with black bars to a different shape.
        // Allow a pixel for rounding on very thin panoramas.
        let share = Double(preview.longSide) / min(Double(limit), max(width, height))
        let shortSide = Double(preview.longSide) * min(width, height) / max(width, height)
        let mismatch = abs(Double(min(image.width, image.height)) - shortSide)
        guard share >= smallestShare, mismatch <= max(1, shortSide * aspectTolerance) else {
            return Preview(image: photo(url, limit: limit))
        }
        return Preview(image: image, interim: share < 1)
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
        if frame == nil && !Task.isCancelled { return Preview(image: await ExtraFrame.read(url, limit: limit)) }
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
        var sharpening = false
        var delivered = 0
    }

    private let cache = NSCache<NSURL, Box>()
    private var pending = [Job]()
    private var running = [UUID: Task<Preview, Never>]()
    private var active = [Kind: Int]()
    private let parallelism: [Kind: Int] = [.image: min(6, max(2, ProcessInfo.processInfo.activeProcessorCount / 2)), .video: 4]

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

    // `finish` can run twice: with an interim preview to fill the tile, then the sharp one.
    func request(_ file: Media, limit: Int, finish: @escaping (Preview) -> Void) -> UUID? {
        if let cached = cached(file, limit: limit) {
            finish(cached)
            return nil
        }
        var job = Job(id: UUID(), file: file, limit: limit, finish: finish)
        // A smaller copy from before a resize beats an empty tile.
        if var smaller = self.cached(file) {
            smaller.interim = true
            job.delivered = smaller.longSide
            finish(smaller)
        }
        pending.append(job)
        pump(file.kind)
        return job.id
    }

    // Keep video decoding from starving photos, and drop queued work as cells leave.
    // Fill every waiting tile before sharpening any of them.
    private func pump(_ kind: Kind) {
        while active[kind, default: 0] < parallelism[kind]!,
              let index = pending.firstIndex(where: { $0.file.kind == kind && !$0.sharpening })
                ?? pending.firstIndex(where: { $0.file.kind == kind }) {
            var job = pending.remove(at: index)
            active[kind, default: 0] += 1
            let task = Task.detached(priority: .userInitiated) { [file = job.file, limit = job.limit, sharpening = job.sharpening] in
                guard !Task.isCancelled else { return Preview(image: nil) }
                switch kind {
                case .image:
                    return sharpening ? Preview(image: Preview.photo(file.url, limit: limit))
                        : Preview.quickPhoto(file.url, limit: limit)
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
                // An interim preview only counts for its own size, so it never blocks sharpening.
                let limit = preview.interim ? preview.longSide : job.limit
                if let image = preview.image, cached(job.file, limit: limit) == nil {
                    let box = Box(preview, file: job.file, limit: limit)
                    cache.setObject(box, forKey: job.file.url as NSURL, cost: image.bytesPerRow * image.height)
                }
                if !task.isCancelled {
                    if preview.interim {
                        if preview.longSide > job.delivered { job.finish(preview) }
                        job.delivered = max(job.delivered, preview.longSide)
                        job.sharpening = true
                        pending.append(job)
                    } else if preview.image != nil || job.delivered == 0 {
                        job.finish(preview)
                    }
                }
                pump(kind)
            }
        }
    }
}
