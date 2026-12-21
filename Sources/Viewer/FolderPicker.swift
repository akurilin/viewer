import AppKit

// NSOpenPanel persists the last directory as a security-scoped bookmark.
// This sheet only keeps paths in memory and lists folders without thumbnailing.
final class FolderPicker: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    enum Mode { case browse, jump }
    private let mode: Mode
    private let field = NSTextField()
    private let table = NSTableView()
    private let up = Button("arrow.up", "Enclosing folder") {}
    private let note = label("", size: 12, color: .secondaryLabelColor)
    private var current: URL
    private var subfolders = [URL]()
    private var job: Task<[URL], Error>?
    private let choose: (URL) -> Void

    init(at directory: URL, mode: Mode, choose: @escaping (URL) -> Void) {
        self.mode = mode
        self.current = directory
        self.choose = choose
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let jump = mode == .jump
        view = Surface(Style.panel)
        view.frame = CGRect(x: 0, y: 0, width: 600, height: jump ? 146 : 430)
        let title = label(jump ? "Go to Folder" : "Open Folder", size: 17, weight: .semibold)
        title.frame = CGRect(x: 22, y: 20, width: 200, height: 26)
        let left: CGFloat = jump ? 20 : 56
        field.frame = CGRect(x: left, y: 55, width: 580 - left, height: 25)
        field.stringValue = current.path
        field.placeholderString = "Enter a folder path"
        field.bezelStyle = .roundedBezel
        field.delegate = self
        field.target = self
        field.action = #selector(goToPath)
        let buttonY = view.bounds.height - 50
        note.frame = CGRect(x: 20, y: buttonY + 7, width: 360, height: 20)
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelPicker))
        cancel.keyEquivalent = "\u{1b}"
        cancel.frame = CGRect(x: 384, y: buttonY, width: 92, height: 32)
        let open = NSButton(title: jump ? "Go" : "Open", target: self, action: #selector(accept))
        open.keyEquivalent = "\r"
        open.frame = CGRect(x: 482, y: buttonY, width: 96, height: 32)
        [title, field, note, cancel, open].forEach(view.addSubview)
        if !jump { addFolderList() }
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        if mode == .jump { focusPath() }
    }

    func focusPath() {
        field.selectText(nil)
    }

    private func addFolderList() {
        up.frame = CGRect(x: 18, y: 53, width: 30, height: 28)
        up.handler = { [weak self] in
            guard let self else { return }
            self.list(self.current.deletingLastPathComponent())
        }
        let places = Surface()
        places.frame = CGRect(x: 13, y: 99, width: 135, height: 262)
        for (index, place) in Place.all.enumerated() {
            let button = Button(place.icon, place.title) { [weak self] in self?.list(place.url) }
            button.imagePosition = .imageLeading
            button.title = "  " + place.title
            button.alignment = .left
            button.frame = CGRect(x: 8, y: index * 34, width: 123, height: 31)
            places.addSubview(button)
        }
        let scroll = NSScrollView(frame: CGRect(x: 152, y: 96, width: 426, height: 268))
        scroll.wantsLayer = true
        scroll.layer?.cornerRadius = 9
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        table.headerView = nil
        table.style = .inset
        table.rowHeight = 28
        table.focusRingType = .none
        table.backgroundColor = Style.canvas
        let column = NSTableColumn(identifier: .init("name"))
        column.width = 388
        table.addTableColumn(column)
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.doubleAction = #selector(enterSelected)
        scroll.documentView = table
        [up, places, scroll].forEach(view.addSubview)
        list(current)
    }

    private func list(_ url: URL) {
        job?.cancel()
        let target = url.standardizedFileURL
        note.stringValue = "Loading…"
        let task = Task.detached(priority: .userInitiated) {
            return try FileManager.default.contentsOfDirectory(at: target, includingPropertiesForKeys: [.isDirectoryKey],
                                                               options: .skipsHiddenFiles).filter { child in
                guard child.hasDirectoryPath else { return false }
                return (try? child.resourceValues(forKeys: [.isPackageKey]))?.isPackage != true
            }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
        job = task
        Task {
            let result = await task.result
            guard !task.isCancelled else { return }
            switch result {
            case .success(let directories):
                current = target
                up.isEnabled = current.path != "/"
                field.stringValue = current.path
                subfolders = directories
                table.deselectAll(nil)
                table.reloadData()
                if !subfolders.isEmpty { table.scrollRowToVisible(0) }
                view.window?.makeFirstResponder(table)
                note.stringValue = subfolders.isEmpty ? "No subfolders" : "Double-click to browse inside a folder."
            case .failure(let error): note.stringValue = error.localizedDescription
            }
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { subfolders.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = NSTableCellView()
        let icon = NSImageView(frame: CGRect(x: 4, y: 4, width: 20, height: 20))
        icon.image = symbol("folder.fill")
        icon.contentTintColor = Style.tint
        cell.addSubview(icon)
        let text = label(subfolders[row].lastPathComponent)
        text.frame = CGRect(x: 33, y: 5, width: 340, height: 18)
        cell.addSubview(text)
        return cell
    }

    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
        subfolders[row].lastPathComponent
    }

    @objc private func goToPath() {
        guard let destination = Self.destination(field.stringValue, from: current) else {
            note.stringValue = "Enter a folder path."
            focusPath()
            return
        }
        if mode == .jump {
            cancelPicker()
            choose(destination)
        } else if field.stringValue == current.path {
            accept()
        } else {
            list(destination)
        }
    }

    // Resolve relative paths against the folder on screen, independent of how Viewer started.
    nonisolated static func destination(_ input: String, from current: URL) -> URL? {
        let path = input.trimmingCharacters(in: .newlines)
        guard !path.isEmpty else { return nil }
        if path.hasPrefix("file://"), let url = URL(string: path) { return url.standardizedFileURL }
        let expanded = (path as NSString).expandingTildeInPath
        return URL(fileURLWithPath: expanded, isDirectory: true, relativeTo: current).absoluteURL.standardizedFileURL
    }

    @objc private func enterSelected() {
        if subfolders.indices.contains(table.clickedRow) { list(subfolders[table.clickedRow]) }
    }

    @objc private func cancelPicker() {
        job?.cancel()
        dismiss(nil)
    }

    @objc private func accept() {
        guard mode == .browse, field.stringValue == current.path else { goToPath(); return }
        let target = subfolders.indices.contains(table.selectedRow) ? subfolders[table.selectedRow] : current
        cancelPicker()
        choose(target)
    }
}

struct Place {
    let title: String
    let icon: String
    let url: URL

    static let all: [Place] = {
        let manager = FileManager.default
        let shortcuts: [(FileManager.SearchPathDirectory, String, String)] = [
            (.desktopDirectory, "Desktop", "desktopcomputer"), (.downloadsDirectory, "Downloads", "arrow.down.circle"),
            (.picturesDirectory, "Pictures", "photo"), (.moviesDirectory, "Movies", "film")
        ]
        var places = [Place(title: "Home", icon: "house", url: manager.homeDirectoryForCurrentUser)]
        for (key, title, icon) in shortcuts {
            if let url = manager.urls(for: key, in: .userDomainMask).first {
                places.append(Place(title: title, icon: icon, url: url))
            }
        }
        // Dropbox lives inside the hidden ~/Library on current versions of macOS, and in the
        // home folder on older setups. Resolve the ~/Dropbox alias so Parent Folder works.
        let home = manager.homeDirectoryForCurrentUser
        if let dropbox = ["Library/CloudStorage/Dropbox", "Dropbox"]
            .map({ home.appendingPathComponent($0, isDirectory: true).resolvingSymlinksInPath() })
            .first(where: { manager.fileExists(atPath: $0.path) }) {
            places.append(Place(title: "Dropbox", icon: "cloud", url: dropbox))
        }
        places.append(Place(title: "Volumes", icon: "externaldrive", url: URL(fileURLWithPath: "/Volumes")))
        return places
    }()
}
