import AVKit
import XCTest
@testable import Viewer

final class LoopingVideoTests: XCTestCase {
    // Generate a short silent movie in memory-backed pixel buffers. No fixtures or
    // external video tools are required to exercise real end-of-playback events.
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
            let frame = try XCTUnwrap(buffer)
            XCTAssertTrue(frames.append(frame, withPresentationTime: CMTime(value: Int64(index), timescale: 4)))
        }
        writer.endSession(atSourceTime: CMTime(value: 1, timescale: 2))
        input.markAsFinished()
        await writer.finishWriting()
        XCTAssertEqual(writer.status, .completed)
    }

    @MainActor
    func testDetailAndHoverLoopUntilStopped() async throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeClip(to: url)

        let context = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        let placeholder = try XCTUnwrap(context?.makeImage())
        let detail = Detail()
        // The player only prepares frames for a view with a size.
        detail.frame = CGRect(x: 0, y: 0, width: 640, height: 480)
        detail.layoutSubtreeIfNeeded()
        let media = Media(url: url, kind: .video, size: 0, modified: Date(), created: Date())
        detail.show(media, index: 0, total: 1, placeholder: placeholder)
        XCTAssertFalse(detail.poster.isHidden)
        let tile = NSView(frame: CGRect(x: 0, y: 0, width: 192, height: 192))
        tile.wantsLayer = true
        let preview = VideoPreview(url: url, in: tile)
        defer { detail.stop(); preview.stop() }
        let full = try XCTUnwrap(detail.subviews.compactMap { ($0 as? AVPlayerView)?.player }.first)
        let layer = try XCTUnwrap(preview.layer?.sublayers?.compactMap { $0 as? AVPlayerLayer }.first)

        // Count actual playhead wraps in both views, including the second restart.
        var last = [0.0, 0.0]
        var wraps = [0, 0]
        let deadline = ContinuousClock.now + .seconds(6)
        while wraps.min()! < 2 && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(20))
            for (index, player) in [full, layer.player].enumerated() {
                guard let seconds = player?.currentTime().seconds, seconds.isFinite else { continue }
                if last[index] - seconds > 0.25 { wraps[index] += 1 }
                last[index] = seconds
            }
        }
        let hover = try XCTUnwrap(layer.player)
        XCTAssertTrue(detail.poster.isHidden, "The thumbnail must uncover the video once it has a frame")
        XCTAssertFalse(full.isMuted)
        XCTAssertTrue(hover.isMuted)
        XCTAssertGreaterThanOrEqual(wraps[0], 2)
        XCTAssertGreaterThanOrEqual(wraps[1], 2)
        detail.togglePlayback()
        preview.stop()
        XCTAssertEqual(full.rate, 0)
        XCTAssertEqual(hover.rate, 0)
    }

    // A drag that starts before the player exists and ends while it loads must still play.
    @MainActor
    func testHoverPlaysAfterAnEarlyPress() async throws {
        _ = NSApplication.shared
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: url) }
        try await writeClip(to: url)
        let tile = NSView(frame: CGRect(x: 0, y: 0, width: 192, height: 192))
        tile.wantsLayer = true
        let preview = VideoPreview(url: url, in: tile)
        defer { preview.stop() }
        let layer = try XCTUnwrap(preview.layer?.sublayers?.compactMap { $0 as? AVPlayerLayer }.first)
        preview.move(CGPoint(x: 20, y: 10))
        XCTAssertTrue(preview.press())
        let deadline = ContinuousClock.now + .seconds(3)
        while layer.player == nil && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(1)) }
        preview.release()
        while layer.player?.rate != 1 && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(layer.player?.rate, 1)
    }
}
