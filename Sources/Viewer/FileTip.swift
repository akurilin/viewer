import AppKit

// File details come from the folder scan, so even a failed thumbnail has a name and dates.
final class FileTip: Surface {
    private static let padding: CGFloat = 12
    private static let textWidth: CGFloat = 268

    init(file: Media, title: String?, duration: String?) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.16, alpha: 0.98).cgColor
        layer?.cornerRadius = 10
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        layer?.shadowOpacity = 0.35
        layer?.shadowRadius = 8

        let inset = Self.padding
        let width = Self.textWidth
        let name = NSTextField(wrappingLabelWithString: file.name)
        name.font = .systemFont(ofSize: 13, weight: .semibold)
        name.lineBreakMode = .byCharWrapping
        name.preferredMaxLayoutWidth = width
        name.frame = CGRect(x: inset, y: inset, width: width, height: ceil(name.intrinsicContentSize.height))
        addSubview(name)

        let kind = file.kind == .image ? "image" : "video"
        let format = "\(file.fileExtension.uppercased()) \(kind)"
        let summary = [format, Preview.sizeText(file.size), duration].compactMap { $0 }.joined(separator: "  ·  ")
        let subtitle = label(summary, size: 12, weight: .medium, color: Style.tint)
        subtitle.frame = CGRect(x: inset, y: name.frame.maxY + 3, width: width, height: 16)
        addSubview(subtitle)

        var y = subtitle.frame.maxY + 8
        func row(_ key: String, _ value: String) {
            let keyWidth: CGFloat = 64
            let caption = label(key, size: 12, color: .secondaryLabelColor)
            let detail = label(value, size: 12)
            caption.frame = CGRect(x: inset, y: y, width: keyWidth, height: 18)
            detail.frame = CGRect(x: inset + keyWidth, y: y, width: width - keyWidth, height: 18)
            addSubview(caption)
            addSubview(detail)
            y += caption.frame.height
        }
        for (caption, date) in [("Created", file.created), ("Modified", file.modified)] where date != .distantPast {
            row(caption, date.formatted(date: .abbreviated, time: .shortened))
        }
        if let title, title != file.name {
            row("Folder", (title as NSString).deletingLastPathComponent)
        }
        setFrameSize(NSSize(width: width + 2 * inset, height: y + inset))
    }

    required init?(coder: NSCoder) { fatalError() }

    // Leave clicks, drags and video scrubbing with the grid underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(beside tile: NSView, in scroll: NSScrollView) {
        guard let host = scroll.superview else { return }
        let gap: CGFloat = 8
        let area = scroll.convert(scroll.bounds, to: host).insetBy(dx: gap, dy: gap)
        let anchor = tile.convert(tile.bounds, to: host)
        let size = frame.size
        var x = anchor.maxX + gap
        var y = anchor.midY - size.height / 2
        if x + size.width > area.maxX { x = anchor.minX - gap - size.width }
        // Large tiles can fill the row. Put the tip above or below the pointer instead.
        if x < area.minX {
            x = anchor.midX - size.width / 2
            let pointer = host.convert(host.window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
            y = pointer.y < area.midY ? pointer.y + gap : pointer.y - gap - size.height
        }
        setFrameOrigin(NSPoint(x: max(area.minX, min(x, area.maxX - size.width)),
                               y: max(area.minY, min(y, area.maxY - size.height))))
        host.addSubview(self)
    }
}
