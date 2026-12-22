import AppKit

enum Style {
    static let canvas = NSColor(white: 0.075, alpha: 1)
    static let panel = NSColor(white: 0.115, alpha: 1)
    static let tint = NSColor(red: 0.43, green: 0.71, blue: 1, alpha: 1)
    static let action = NSColor(srgbRed: 0.12, green: 0.39, blue: 0.86, alpha: 1)
    static let header: CGFloat = 56
    static let sidebar: CGFloat = 206
}

class Surface: NSView {
    override var isFlipped: Bool { true }

    convenience init(_ color: NSColor) {
        self.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = color.cgColor
    }
}

// The transparent title bar extends into our content. Let its empty regions
// start a native drag on the activating click, while controls handle their own clicks.
class WindowSurface: Surface {
    private func inHeader(_ event: NSEvent) -> Bool {
        convert(event.locationInWindow, from: nil).y < Style.header
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        event.map(inHeader) ?? false
    }

    override func mouseDown(with event: NSEvent) {
        guard inHeader(event), let window else { super.mouseDown(with: event); return }
        if event.clickCount == 2 { window.performZoom(nil); return }
        // The system moves the window from here. Repositioning it on drag events as well makes it shake.
        window.performDrag(with: event)
    }
}

func symbol(_ name: String, size: CGFloat = 14) -> NSImage? {
    NSImage(systemSymbolName: name, accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
}

func label(_ title: String, size: CGFloat = 13, weight: NSFont.Weight = .regular,
           color: NSColor = .labelColor) -> NSTextField {
    let field = NSTextField(labelWithString: title)
    field.font = .systemFont(ofSize: size, weight: weight)
    field.textColor = color
    field.lineBreakMode = .byTruncatingMiddle
    return field
}

final class Button: NSButton {
    var handler: (() -> Void)?
    private var hovered = false { didSet { needsDisplay = true } }
    var primary = false
    var active = false { didSet { needsDisplay = true } }

    convenience init(_ icon: String, _ hint: String, handler: @escaping () -> Void) {
        self.init(frame: .zero)
        self.handler = handler
        title = ""
        image = symbol(icon)
        imagePosition = .imageOnly
        isBordered = false
        focusRingType = .none
        toolTip = hint
        setAccessibilityLabel(hint)
        target = self
        action = #selector(pressed)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .inVisibleRect, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }

    @objc private func pressed() { handler?() }
    override func mouseEntered(with event: NSEvent) { hovered = true }
    override func mouseExited(with event: NSEvent) { hovered = false }

    override func draw(_ dirtyRect: NSRect) {
        if primary || active || (isEnabled && (hovered || isHighlighted)) {
            let color = primary ? Style.action : active ? Style.tint : NSColor.white
            let alpha = primary ? (isHighlighted ? 0.75 : 1) : (active || isHighlighted ? 0.17 : 0.08)
            color.withAlphaComponent(alpha).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
        }
        super.draw(dirtyRect)
    }
}

final class TrashNotice: Surface {
    private static let lifetime: Duration = .seconds(7)
    private let message = label("", weight: .medium)
    let undo = NSButton(title: "Undo", target: nil, action: nil)
    private let close = Button("xmark", "Dismiss") {}
    private var timeout: Task<Void, Never>?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.19, alpha: 0.98).cgColor
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        undo.isBordered = false
        undo.font = .systemFont(ofSize: 13, weight: .semibold)
        undo.contentTintColor = Style.tint
        undo.toolTip = "Undo Move to Trash (⌘Z)"
        close.image = symbol("xmark", size: 10)
        close.handler = { [weak self] in self?.dismiss() }
        [message, undo, close].forEach(addSubview)
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        message.frame = CGRect(x: 16, y: 14, width: bounds.width - 116, height: 18)
        undo.frame = CGRect(x: bounds.width - 96, y: 8, width: 54, height: 30)
        close.frame = CGRect(x: bounds.width - 36, y: 9, width: 28, height: 28)
    }

    func show(_ entries: [TrashEntry]) {
        let description = entries.count == 1 ? "“\(entries[0].file.name)”" : "\(entries.count.formatted()) items"
        message.stringValue = "Moved \(description) to Trash"
        message.toolTip = message.stringValue
        isHidden = false
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: Self.lifetime) } catch { return }
            self?.dismiss()
        }
    }

    func dismiss() {
        timeout?.cancel()
        isHidden = true
    }
}

final class DropSurface: WindowSurface {
    var open: ((URL) -> Void)?
    private func url(_ sender: NSDraggingInfo) -> URL? {
        // Releasing a drag back over Viewer should leave the grid alone.
        guard !(sender.draggingSource is MediaGrid) else { return nil }
        return (sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.first
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard url(sender) != nil else { return [] }
        layer?.borderColor = Style.tint.cgColor
        layer?.borderWidth = 2
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { layer?.borderWidth = 0 }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        layer?.borderWidth = 0
        guard let url = url(sender) else { return false }
        open?(url)
        return true
    }
}

final class EmptyState: WindowSurface {
    let art = NSImageView()
    let title = label("", size: 24, weight: .semibold)
    let note = label("", size: 14, color: .secondaryLabelColor)
    let button = Button("folder", "Open Folder (⌘O)") {}

    init() {
        super.init(frame: .zero)
        art.image = NSImage(named: "Landscape") ?? symbol("photo.stack", size: 72)
        art.imageScaling = .scaleProportionallyUpOrDown
        button.image = nil
        button.imagePosition = .noImage
        button.attributedTitle = NSAttributedString(string: "Open Folder…", attributes: [
            .foregroundColor: NSColor.white,
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold)
        ])
        button.primary = true
        for field in [title, note] { field.alignment = .center }
        [art, title, note, button].forEach(addSubview)
        show("Browse your media", "Drop a folder, image or video here", welcome: true)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ headline: String, _ detail: String, welcome: Bool = false) {
        title.stringValue = headline
        note.stringValue = detail
        art.isHidden = !welcome
        isHidden = false
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let y = bounds.midY + (art.isHidden ? -58 : -18)
        art.frame = CGRect(x: bounds.midX - 93, y: y - 146, width: 186, height: 136)
        title.frame = CGRect(x: 8, y: y, width: bounds.width - 16, height: 32)
        note.frame = CGRect(x: 8, y: y + 39, width: bounds.width - 16, height: 22)
        button.frame = CGRect(x: bounds.midX - 77, y: y + 84, width: 154, height: 36)
    }
}

final class Sidebar: WindowSurface, NSTableViewDataSource, NSTableViewDelegate {
    private let table = NSTableView()
    private let scroll = NSScrollView()
    /// Bottom-left link to set, open or remove the starter folder.
    let starterLink = Button("star", "Choose the folder Viewer opens with") {}
    var starter: URL? { didSet { updateStarterLink() } }
    private struct Row {
        let title: String
        var icon: String?
        var url: URL?
    }
    private var rows = [Row]()
    private var current: URL?
    var go: ((URL) -> Void)?
    var hasFocus: Bool { window?.firstResponder === table }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = Style.panel.cgColor
        table.addTableColumn(NSTableColumn(identifier: .init("folder")))
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.focusRingType = .none
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(openFolder)
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        starterLink.imagePosition = .imageLeading
        starterLink.alignment = .left
        starterLink.font = .systemFont(ofSize: 12)
        starterLink.contentTintColor = .secondaryLabelColor
        starterLink.cell?.lineBreakMode = .byTruncatingMiddle
        [scroll, starterLink].forEach(addSubview)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        scroll.frame = CGRect(x: 9, y: Style.header, width: bounds.width - 18, height: bounds.height - Style.header - 44)
        table.tableColumns.first?.width = scroll.contentSize.width
        starterLink.frame = CGRect(x: 21, y: bounds.height - 36, width: bounds.width - 30, height: 26)
    }

    // ☆ Set Starter Folder   nothing chosen yet
    // ☆ Starter: Pictures    chosen, but browsing somewhere else
    // ★ Starter Folder       this is the one
    private func updateStarterLink() {
        let isHere = starter != nil && starter?.path == current?.path
        starterLink.image = symbol(isHere ? "star.fill" : "star", size: 11)
        let title = isHere ? "Starter Folder" : starter.map { "Starter: \($0.lastPathComponent)" } ?? "Set Starter Folder"
        starterLink.title = " " + title
        starterLink.setAccessibilityLabel(title)
    }

    func update(_ folder: Folder) {
        let changedFolder = current != folder.url
        // Keep the selection on the same folder when a live update shifts the rows.
        let selected = !changedFolder && table.selectedRow >= 0 ? rows[table.selectedRow].url : folder.url
        current = folder.url
        updateStarterLink()
        rows = [Row(title: "Places")]
        rows += Place.all.map { Row(title: $0.title, icon: $0.icon, url: $0.url) }
        rows.append(Row(title: "Subfolders"))
        if let parent = folder.parent {
            rows.append(Row(title: "..", icon: "arrow.up", url: parent))
        }
        if folder.directories.isEmpty { rows.append(Row(title: "No subfolders", icon: "minus")) }
        rows += folder.directories.map { Row(title: $0.lastPathComponent, icon: "folder", url: $0) }
        table.reloadData()
        if let selected, let index = rows.firstIndex(where: { $0.url == selected }) {
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        } else {
            table.deselectAll(nil)
        }
        if changedFolder { table.scrollRowToVisible(0) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { rows[row].icon == nil ? 36 : 31 }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { rows[row].url != nil }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row index: Int) -> NSView? {
        let row = rows[index]
        let cell = NSTableCellView()
        let heading = row.icon == nil
        let field = label(row.title, size: heading ? 11 : 13, weight: heading ? .semibold : .regular,
                          color: row.url == nil ? .secondaryLabelColor : .labelColor)
        let x: CGFloat = heading ? 10 : 36
        field.frame = CGRect(x: x, y: 6, width: Style.sidebar - x - 24, height: 18)
        cell.addSubview(field)
        cell.toolTip = row.url?.path
        if let icon = row.icon {
            let image = NSImageView(frame: CGRect(x: 9, y: 6, width: 19, height: 19))
            image.image = symbol(icon, size: 13)
            image.contentTintColor = index <= Place.all.count ? Style.tint : .secondaryLabelColor
            cell.addSubview(image)
        }
        return cell
    }

    @objc private func openFolder() {
        guard rows.indices.contains(table.clickedRow), let url = rows[table.clickedRow].url else { return }
        go?(url)
    }
}
