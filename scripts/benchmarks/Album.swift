import Foundation
import ImageIO
import UniformTypeIdentifiers

// Repeat the same camera roll at distinct paths. Each file has its own inode and
// contents on disk. The two builds share one offline album, including encoder output.
enum Album {
    static let count = 2_000
    static let cycle = 50
    static let burst = 12
    static let block = 2 * cycle
    static let direct = count - block
    static let firstWidth = 4_032
    static let firstHeight = 3_024

    static func format(_ index: Int) -> UTType {
        switch index % cycle {
        case burst: return .png
        case burst + 1: return .heic
        default: return .jpeg
        }
    }

    static func name(_ index: Int) -> String {
        "Frame \(index).\(format(index).preferredFilenameExtension!)"
    }

    static func generate(in folder: URL, source: URL) throws {
        guard let input = CGImageSourceCreateWithURL(source as CFURL, nil),
              let landscape = CGImageSourceCreateImageAtIndex(input, 0, nil) else { throw Failure.image }
        for slot in 0..<block {
            let encoded = try autoreleasepool { try encode(landscape, slot: slot) }
            for index in stride(from: slot, to: count, by: block) {
                try encoded.write(to: folder.appendingPathComponent(name(index)))
            }
        }
    }

    static func encode(_ source: CGImage, slot: Int) throws -> Data {
        let large = slot < burst
        let width = large ? (slot % 3 == 2 ? 6_000 : firstWidth) : 800
        let height = large ? (width == firstWidth ? firstHeight : 4_000) : 600
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Failure.image }
        // Different crops and a little seeded grain give JPEG actual texture to decode.
        let offset = slot * 7
        context.draw(source, in: CGRect(x: -offset, y: -offset, width: width + offset, height: height + offset))
        var seed = UInt32(slot + 1)
        let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
        for i in stride(from: 0, to: width * height * 4, by: 4) {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let grain = Int(seed >> 29) - 4
            for channel in 0..<3 { pixels[i + channel] = UInt8(clamping: Int(pixels[i + channel]) + grain) }
        }
        let data = NSMutableData()
        let type = format(slot)
        guard let image = context.makeImage(),
              let output = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)
        else { throw Failure.image }
        let orientation: CGImagePropertyOrientation = slot.isMultiple(of: 2) ? .up : .right
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.82,
            kCGImageDestinationEmbedThumbnail: slot % 4 < 2,
            kCGImagePropertyOrientation: orientation.rawValue
        ]
        CGImageDestinationAddImage(output, image, options as CFDictionary)
        guard CGImageDestinationFinalize(output) else { throw Failure.image }
        return data as Data
    }

    enum Failure: Error { case image }
}
