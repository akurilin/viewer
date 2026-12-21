import AppKit

// Optional local fallback for containers that AVFoundation cannot thumbnail.
// Pass a file descriptor, keeping the path out of command-line arguments.
enum ExtraFrame {
    private static let ffmpeg = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }

    // Reading from a process blocks its thread, so stay off the shared Swift ones.
    // FFmpeg decodes in software. Two at once keep the rest of the app responsive.
    private static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 2
        queue.qualityOfService = .userInitiated
        return queue
    }()

    static func read(_ url: URL, limit: Int) async -> CGImage? {
        let extraction = Extraction()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { result in
                queue.addOperation { result.resume(returning: extract(url, limit: limit, extraction)) }
            }
        } onCancel: {
            extraction.cancel()
        }
    }

    // Tiles that scroll away must not hold up visible ones, whether waiting or running.
    private final class Extraction: @unchecked Sendable {
        private let lock = NSLock()
        private var process: Process?
        private var cancelled = false

        func start(_ process: Process) -> Bool {
            lock.withLock {
                guard !cancelled, (try? process.run()) != nil else { return false }
                self.process = process
                return true
            }
        }

        func cancel() {
            lock.withLock {
                cancelled = true
                process?.terminate()
            }
        }
    }

    private static func extract(_ url: URL, limit: Int, _ extraction: Extraction) -> CGImage? {
        guard let ffmpeg, let input = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? input.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ffmpeg)
        process.arguments = ["-nostdin", "-v", "error", "-protocol_whitelist", "fd", "-threads", "2",
                             "-i", "fd:", "-frames:v", "1", "-vf",
                             "scale=\(limit):\(limit):force_original_aspect_ratio=decrease",
                             "-f", "image2pipe", "-vcodec", "mjpeg", "-"]
        let output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard extraction.start(process) else { return nil }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}

// Load only the VLC 3 ABI, on demand. Viewer still works without VLC installed.
private final class VLC {
    typealias Handle = UnsafeMutableRawPointer
    typealias Command = @convention(c) (Handle) -> Void
    typealias Option = @convention(c) (Handle, UnsafePointer<CChar>) -> Void
    typealias SetPause = @convention(c) (Handle, Int32) -> Void
    typealias Status = @convention(c) (Handle) -> Int32
    typealias Time = @convention(c) (Handle) -> Int64
    typealias Create = @convention(c) (Int32, UnsafePointer<UnsafePointer<CChar>?>) -> Handle?
    static let shared = VLC()

    let instance: Handle
    let media: @convention(c) (Handle, UnsafePointer<CChar>) -> Handle?
    let createPlayer: @convention(c) (Handle) -> Handle?
    let releaseMedia: Command
    let addOption: Option
    let setPause: SetPause
    let attach: @convention(c) (Handle, Handle) -> Void
    let play: Status
    let pause: Command
    let stop: Command
    let releasePlayer: Command
    let length: Time
    let time: Time
    let state: Status
    let seek: @convention(c) (Handle, Int64) -> Void

    private init?() {
        let root = "/Applications/VLC.app/Contents/MacOS/"
        guard dlopen(root + "lib/libvlccore.dylib", RTLD_NOW) != nil,
              let library = dlopen(root + "lib/libvlc.5.dylib", RTLD_NOW) else { return nil }
        func bind<T>(_ name: String, _ type: T.Type) -> T? {
            guard let address = dlsym(library, "libvlc_" + name) else { return nil }
            return unsafeBitCast(address, to: type)
        }
        guard let initialize = bind("new", Create.self),
              let media = bind("media_new_path", (@convention(c) (Handle, UnsafePointer<CChar>) -> Handle?).self),
              let createPlayer = bind("media_player_new_from_media", (@convention(c) (Handle) -> Handle?).self),
              let releaseMedia = bind("media_release", Command.self),
              let addOption = bind("media_add_option", Option.self),
              let setPause = bind("media_player_set_pause", SetPause.self),
              let attach = bind("media_player_set_nsobject", (@convention(c) (Handle, Handle) -> Void).self),
              let play = bind("media_player_play", Status.self),
              let pause = bind("media_player_pause", Command.self),
              let stop = bind("media_player_stop", Command.self),
              let releasePlayer = bind("media_player_release", Command.self),
              let length = bind("media_player_get_length", Time.self),
              let time = bind("media_player_get_time", Time.self),
              let state = bind("media_player_get_state", Status.self),
              let seek = bind("media_player_set_time", (@convention(c) (Handle, Int64) -> Void).self) else { return nil }

        setenv("VLC_PLUGIN_PATH", root + "plugins", 1)
        let flags = ["--ignore-config", "--no-media-library", "--no-video-title-show",
                     "--no-metadata-network-access", "--quiet"]
        let storage = flags.map { strdup($0) }
        defer { storage.forEach { free($0) } }
        let arguments = storage.map { UnsafePointer($0) }
        guard let instance = initialize(Int32(flags.count), arguments) else { return nil }
        self.instance = instance
        self.media = media
        self.createPlayer = createPlayer
        self.releaseMedia = releaseMedia
        self.addOption = addOption
        self.setPause = setPause
        self.attach = attach
        self.play = play
        self.pause = pause
        self.stop = stop
        self.releasePlayer = releasePlayer
        self.length = length
        self.time = time
        self.state = state
        self.seek = seek
    }
}

final class ExtraPlayer: Surface {
    private enum State: Int32 { case playing = 3, paused = 4, ended = 6, error = 7 }
    private let play = Button("play.fill", "Play or pause (Space)") {}
    private let slider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let time = label("", size: 12, color: .secondaryLabelColor)
    private var output: NSView?
    private var timer: Timer?
    private var player: VLC.Handle?
    private var generation = UUID()
    private var failed: (() -> Void)?
    private let preview: Bool

    init(preview: Bool = false) {
        self.preview = preview
        super.init(frame: .zero)
        isHidden = true
        guard !preview else { return }
        slider.target = self
        slider.action = #selector(seek)
        play.handler = { [weak self] in self?.toggle() }
        time.alignment = .right
        [play, slider, time].forEach(addSubview)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let y = preview ? bounds.height : bounds.height - 44
        output?.frame = CGRect(x: 0, y: 0, width: bounds.width, height: y)
        guard !preview else { return }
        play.frame = CGRect(x: 15, y: y + 3, width: 34, height: 32)
        slider.frame = CGRect(x: 60, y: y + 9, width: bounds.width - 215, height: 20)
        time.frame = CGRect(x: bounds.width - 150, y: y + 11, width: 127, height: 18)
    }

    func start(_ file: URL, ready: @escaping () -> Void, failed: @escaping () -> Void) {
        self.failed = failed
        let token = generation
        Task { [self] in
            let engine = await Task.detached(priority: .userInitiated) { VLC.shared }.value
            guard generation == token else { return }
            guard let engine, let media = engine.media(engine.instance, file.path) else { failed(); return }
            defer { engine.releaseMedia(media) }
            // VLC 3 treats negative repeat counts as zero. Its largest positive
            // count keeps even short clips looping for the lifetime of the viewer.
            engine.addOption(media, ":input-repeat=\(Int32.max)")
            if preview { engine.addOption(media, ":no-audio") }
            guard let handle = engine.createPlayer(media) else { failed(); return }
            let canvas = NSView()
            output = canvas
            addSubview(canvas)
            needsLayout = true
            layoutSubtreeIfNeeded()
            engine.attach(handle, Unmanaged.passUnretained(canvas).toOpaque())
            player = handle
            guard engine.play(handle) == 0 else { stop(); failed(); return }
            isHidden = false
            ready()
            guard !preview else { return }
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.update() }
        }
    }

    // The grid supplies its own timeline and clock for silent previews.
    func previewTimes() -> (elapsed: Double, duration: Double)? {
        guard let player, let engine = VLC.shared else { return nil }
        let state = State(rawValue: engine.state(player))
        if state == .error { failed?(); stop(); return nil }
        guard state == .playing || state == .paused else { return nil }
        return (max(0, Double(engine.time(player)) / 1000), Double(engine.length(player)) / 1000)
    }

    func seekPreview(to seconds: Double) {
        if let player { VLC.shared?.seek(player, Int64(seconds * 1000)) }
    }

    func pausePreview(_ paused: Bool) {
        if let player { VLC.shared?.setPause(player, paused ? 1 : 0) }
    }

    private func update() {
        guard let player, let engine = VLC.shared else { return }
        let state = State(rawValue: engine.state(player))
        if state == .error { failed?(); stop(); return }
        play.image = symbol(state == .playing ? "pause.fill" : "play.fill")
        let total = max(1, Double(engine.length(player)))
        slider.maxValue = total
        slider.doubleValue = max(0, Double(engine.time(player)))
        time.stringValue = Preview.clockText(slider.doubleValue / 1000) + " / " + Preview.clockText(total / 1000)
    }

    @objc private func seek() {
        if let player { VLC.shared?.seek(player, Int64(slider.doubleValue)) }
    }

    func toggle() {
        guard let player, let engine = VLC.shared else { return }
        if State(rawValue: engine.state(player)) == .ended {
            engine.stop(player)
            _ = engine.play(player)
        } else { engine.pause(player) }
    }

    func stop() {
        generation = UUID()
        timer?.invalidate()
        timer = nil
        failed = nil
        isHidden = true
        guard let player, let engine = VLC.shared else { return }
        self.player = nil
        let canvas = output
        output = nil
        // VLC can wait on AppKit while tearing down its video surface.
        Task {
            await Task.detached {
                engine.stop(player)
                engine.releasePlayer(player)
            }.value
            canvas?.removeFromSuperview()
        }
    }
}
