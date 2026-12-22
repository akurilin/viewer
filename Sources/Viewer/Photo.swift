import AppKit
import ImageIO
import IOSurface
import UniformTypeIdentifiers

/// Pixels that a layer can show without any work on the main thread.
///
/// Core Animation copies an ordinary CGImage while committing the frame, which froze
/// the window for 37 ms on a 12 MP JPEG and 143 ms at 48 MP. An IOSurface is already
/// shared with the GPU, so that copy happens here, in the background, instead.
struct Photo: @unchecked Sendable {
    let contents: Any
    /// Upright size of the original. `decoded` is smaller for a reduced JPEG.
    let size: CGSize
    let decoded: CGSize
    let bytes: Int

    private static let largestTexture = 16_384
    private static let jpegReductions = [8, 4, 2]
    private static let surfaceBacked: Set<UTType> = Set([.heic, .heif, UTType("public.avif")].compactMap { $0 })

    var isComplete: Bool { decoded == size }

    /// Whether there is a pixel for every screen pixel at fit size. Nil asks for the original.
    func covers(_ viewport: CGSize?) -> Bool {
        guard let viewport, !isComplete else { return isComplete }
        return decoded.width + 1 >= size.width * Self.fitScale(size, in: viewport)
    }

    private static func fitScale(_ size: CGSize, in viewport: CGSize) -> CGFloat {
        min(1, viewport.width / size.width, viewport.height / size.height)
    }

    /// Returns nil for unreadable files, or before decoding when the result would exceed `budget` bytes.
    static func decode(_ url: URL, covering viewport: CGSize?, budget: Int = .max) -> Photo? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = info[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = info[kCGImagePropertyPixelHeight] as? Int, height > 0 else { return nil }
        let type = CGImageSourceGetType(source).flatMap { UTType($0 as String) }
        let orientation = (info[kCGImagePropertyOrientation] as? UInt32).flatMap(CGImagePropertyOrientation.init) ?? .up
        let deep = (info[kCGImagePropertyDepth] as? Int ?? 8) > 8
        let size = orientation.swapsAxes ? CGSize(width: height, height: width) : CGSize(width: width, height: height)

        // JPEG can skip pixels while decoding. A 48 MP photo at half size still exceeds
        // a 3024 px wide window and is ready several times sooner.
        var reduction = 1
        if type == .jpeg, let viewport {
            let scale = fitScale(size, in: viewport)
            reduction = jpegReductions.first { CGFloat($0) * scale <= 1 } ?? 1
        }
        guard (width / reduction) * (height / reduction) * (deep ? 8 : 4) <= budget else { return nil }

        if type == .jpeg || type == .png, !deep, max(width, height) / reduction <= largestTexture {
            let options: [CFString: Any] = [kCGImageSourceShouldCacheImmediately: true,
                                            kCGImageSourceSubsampleFactor: reduction]
            if let image = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary),
               !Task.isCancelled, let surface = surface(image, orientation: orientation) {
                let upright = CGSize(width: surface.width, height: surface.height)
                return Photo(contents: surface, size: reduction == 1 ? upright : size, decoded: upright,
                             bytes: surface.allocationSize)
            }
        }
        guard !Task.isCancelled, let image = Preview.photo(url, limit: Int(Int32.max)) else { return nil }
        let upright = CGSize(width: image.width, height: image.height)
        // Copying a format that ImageIO already decodes into an IOSurface only costs time.
        let shared = type.map(surfaceBacked.contains) ?? false
        if !shared, !Task.isCancelled, let surface = surface(image) {
            return Photo(contents: surface, size: upright, decoded: upright, bytes: surface.allocationSize)
        }
        return Photo(contents: image, size: upright, decoded: upright, bytes: image.bytesPerRow * image.height)
    }

    /// Copy into GPU-shareable memory, applying EXIF rotation on the way. Deep images
    /// keep their precision as half floats. Nil means the caller should use the CGImage.
    static func surface(_ image: CGImage, orientation: CGImagePropertyOrientation = .up) -> IOSurface? {
        let turned = orientation.swapsAxes
        let width = turned ? image.height : image.width
        let height = turned ? image.width : image.height
        guard max(width, height) <= largestTexture else { return nil }

        // Gray, CMYK and indexed images can't be drawn into as is. Convert those to sRGB.
        let native = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil }
        guard let space = native ?? CGColorSpace(name: CGColorSpace.sRGB),
              let profile = space.copyPropertyList() else { return nil }
        let deep = image.bitsPerComponent > 8
        let bitmap = deep
            ? CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
            : CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let surface = IOSurface(properties: [
            .width: width, .height: height, .bytesPerElement: deep ? 8 : 4,
            .pixelFormat: deep ? kCVPixelFormatType_64RGBAHalf : kCVPixelFormatType_32BGRA
        ]) else { return nil }
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        guard let context = CGContext(data: surface.baseAddress, width: width, height: height,
                                      bitsPerComponent: deep ? 16 : 8, bytesPerRow: surface.bytesPerRow,
                                      space: space, bitmapInfo: bitmap) else { return nil }
        context.setBlendMode(.copy)
        context.interpolationQuality = .none
        context.concatenate(orientation.upright(width: CGFloat(width), height: CGFloat(height)))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.flush()
        IOSurfaceSetValue(surface, kIOSurfaceColorSpace, profile)
        return surface
    }
}

extension CGImagePropertyOrientation {
    var swapsAxes: Bool { [.left, .leftMirrored, .right, .rightMirrored].contains(self) }

    /// Map stored pixels to an upright canvas of the given size, with the origin at the bottom left.
    fileprivate func upright(width w: CGFloat, height h: CGFloat) -> CGAffineTransform {
        switch self {
        case .up: return .identity
        case .upMirrored: return CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0)
        case .down: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
        case .downMirrored: return CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)
        case .leftMirrored: return CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: w, ty: h)
        case .right: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: h)
        case .rightMirrored: return CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case .left: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: w, ty: 0)
        }
    }
}

// Each lane decodes one photo at a time, so a burst of arrow keys never
// decompresses a whole run of RAW files in parallel.
private actor DecodeLane {
    func photo(_ file: Media, covering viewport: CGSize?, budget: Int = .max) -> Photo? {
        guard !Task.isCancelled else { return nil }
        return autoreleasepool { Photo.decode(file.url, covering: viewport, budget: budget) }
    }

    func animation(_ file: Media) -> NSImage? {
        Task.isCancelled ? nil : NSImage(contentsOf: file.url)
    }
}

/// Decodes the open photo and, once that is on screen, the one likely to follow.
///
///     → pressed ── cached? ─────────────── yes ─→ shown in the same frame
///                  │ no
///                  ├─ being preloaded? ── yes ─→ wait for that decode
///                  └─ no ─→ focused lane (never queued behind a preload)
@MainActor
final class PhotoLoader {
    private final class Box: NSObject {
        let file: Media
        let photo: Photo
        init(_ photo: Photo, file: Media) {
            self.file = file
            self.photo = photo
        }
    }

    // Three 48 MP photos take almost 600 MB. Scale with the Mac: 256 MB of 8 GB, up to 768 MB.
    private static let budget = min(768 * 1024 * 1024, Int(ProcessInfo.processInfo.physicalMemory / 32))
    private let cache = NSCache<NSURL, Box>()
    private let focusedLane = DecodeLane()
    private let aheadLane = DecodeLane()
    private var ahead: (file: Media, task: Task<Photo?, Never>)?

    init() { cache.totalCostLimit = Self.budget }

    func cached(_ file: Media, covering viewport: CGSize?) -> Photo? {
        guard let box = cache.object(forKey: file.url as NSURL),
              box.file == file, box.photo.covers(viewport) else { return nil }
        return box.photo
    }

    func load(_ file: Media, covering viewport: CGSize?) async -> Photo? {
        if let photo = cached(file, covering: viewport) { return photo }
        if let ahead, ahead.file == file, let photo = await ahead.task.value, photo.covers(viewport) { return photo }
        let photo = await focusedLane.photo(file, covering: viewport)
        if let photo, !Task.isCancelled { store(photo, for: file) }
        return photo
    }

    func animation(_ file: Media) async -> NSImage? { await focusedLane.animation(file) }

    /// `shownBytes` is the open photo, which stays in memory even if the cache lets go of it.
    func preload(_ file: Media, covering viewport: CGSize, alongside shownBytes: Int = 0) {
        guard ahead?.file != file, cached(file, covering: viewport) == nil else { return }
        ahead?.task.cancel()
        ahead = (file, Task(priority: .utility) { [weak self, aheadLane] in
            let photo = await aheadLane.photo(file, covering: viewport, budget: Self.budget - shownBytes)
            guard let self, !Task.isCancelled else { return photo }
            // Store before returning. An arrow press waiting on this decode may immediately
            // start the next preload, which cancels this one.
            if let photo { store(photo, for: file) }
            ahead = nil
            return photo
        })
    }

    /// Give the memory back when the viewer returns to the grid.
    func clear() {
        ahead?.task.cancel()
        ahead = nil
        cache.removeAllObjects()
    }

    private func store(_ photo: Photo, for file: Media) {
        cache.setObject(Box(photo, file: file), forKey: file.url as NSURL, cost: photo.bytes)
    }
}
