import AppKit

final class Browser: NSViewController, NSCollectionViewDataSource, NSCollectionViewDelegate {
    private let sidebar = Sidebar()
    private let header = WindowSurface(Style.canvas)
    private let toggle = Button("sidebar.left", "Toggle Sidebar (⌘S)") {}
    private let open = Button("folder.badge.plus", "Open Folder (⌘O)") {}
    private let back = Button("chevron.left", "Back (⌘[)") {}
    private let forward = Button("chevron.right", "Forward (⌘])") {}
    private let up = Button("arrow.up", "Parent Folder (⌘↑)") {}
    private let folderButton = Button("chevron.down", "Enclosing folders") {}
    private let count = label("", size: 12, color: .secondaryLabelColor)
    private let filter = Button("line.3.horizontal.decrease.circle", "Filter media") {}
    private let subfolders = Button("square.stack.3d.up", "Include Subfolders (⇧⌘S)") {}
    private let sort = Button("arrow.up.arrow.down", "Sort by") {}
    private let slider = NSSlider(value: GridLayout.defaultSize, minValue: 84, maxValue: 340, target: nil, action: nil)
    private let grid = MediaGrid()
    private let gridLayout = GridLayout()
    private let scroll = NSScrollView()
    private let empty = EmptyState()
    private let detail = Detail()
    private let notice = TrashNotice()
    private var trashHistory = [TrashEntry]()
    private var changingFiles = false {
        didSet { notice.undo.isEnabled = !changingFiles }
    }
    private let thumbnails = Thumbnails()
    private let spinner = NSProgressIndicator()

    private var folder: Folder?
    private var files = [Media]()
    private var options = DisplayOptions()
    /// Show the media of every folder below this one in the same grid.
    private var includeSubfolders = false { didSet { subfolders.active = includeSubfolders } }
    private var navigation = Navigation()
    private var scan: Task<(Folder, FolderMonitor?), Error>?
    private var monitor: FolderMonitor?
    private var sorting: Task<([Media], Int?)?, Never>?
    private var focused: Int?
    /// Which way the arrow keys last moved, so the viewer decodes the right neighbor early.
    private var direction = 1
    /// A file opened directly. It is on screen before the listing of its folder arrives.
    private var opened: Media?
    private var sidebarVisible = true
    private let starter: StarterFolder

    init(starter: StarterFolder = StarterFolder()) {
        self.starter = starter
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func loadView() {
        let root = DropSurface(Style.canvas)
        root.registerForDraggedTypes([.fileURL])
        root.open = { [weak self] in self?.openURL($0) }
        view = root
        grid.collectionViewLayout = gridLayout
        grid.backgroundColors = [.clear]
        grid.isSelectable = true
        grid.register(Tile.self, forItemWithIdentifier: Tile.reuseID)
        grid.dataSource = self
        grid.delegate = self
        grid.show = { [weak self] in self?.showDetail($0) }
        grid.trashMenu = { [weak self] file in
            guard let self else { return nil }
            let menu = NSMenu()
            menu.addItem(self.trashItem(for: file))
            return menu
        }
        notice.undo.target = self
        notice.undo.action = #selector(undoTrash(_:))
        grid.autoresizingMask = [.width]
        scroll.documentView = grid
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false

        slider.target = self
        slider.action = #selector(resizeTiles)
        slider.isContinuous = true
        slider.controlSize = .small
        slider.toolTip = "Thumbnail size"
        folderButton.imagePosition = .imageTrailing
        folderButton.image = symbol("chevron.down", size: 10)
        folderButton.font = .systemFont(ofSize: 14, weight: .semibold)
        folderButton.cell?.lineBreakMode = .byTruncatingMiddle
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        [back, forward, up, folderButton, count, slider, subfolders, filter, sort].forEach(header.addSubview)
        [scroll, sidebar, header, toggle, open, empty, detail, spinner, notice].forEach(root.addSubview)
        [sidebar, header, toggle, open].forEach { $0.isHidden = true }

        empty.button.handler = { [weak self] in self?.choose() }
        open.handler = empty.button.handler
        sidebar.go = { [weak self] in self?.browse($0) }
        sidebar.starter = starter.url
        sidebar.starterLink.handler = { [weak self] in
            guard let self else { return }
            starterMenu().present(sidebar.starterLink)
        }
        toggle.handler = { [weak self] in self?.toggleSidebar() }
        back.handler = { [weak self] in self?.navigate(.back) }
        forward.handler = { [weak self] in self?.navigate(.forward) }
        up.handler = { [weak self] in self?.parentFolder() }
        folderButton.handler = { [weak self] in self?.pathMenu() }
        subfolders.handler = { [weak self] in self?.toggleSubfolders(nil) }
        sort.handler = { [weak self] in self?.sortMenu() }
        filter.handler = { [weak self] in self?.filterMenu() }
        detail.close.handler = { [weak self] in self?.dismissDetail() }
        detail.previous.handler = { [weak self] in self?.step(-1) }
        detail.next.handler = { [weak self] in self?.step(1) }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let bounds = view.bounds
        let left: CGFloat = sidebar.isHidden ? 0 : Style.sidebar
        sidebar.frame = CGRect(x: 0, y: 0, width: Style.sidebar, height: bounds.height)
        toggle.frame = CGRect(x: 88, y: 12, width: 34, height: 32)
        open.frame = CGRect(x: 130, y: 12, width: 34, height: 32)
        let x: CGFloat = sidebar.isHidden ? 170 : left + 8
        let w = bounds.width - x
        header.frame = CGRect(x: x, y: 0, width: w, height: Style.header)
        for (index, button) in [back, forward, up].enumerated() {
            button.frame = CGRect(x: 31 * index, y: 12, width: 30, height: 32)
        }
        slider.isHidden = w < 600
        let trailing: CGFloat = slider.isHidden ? 134 : 248
        let available = max(40, w - trailing - 108)
        let titleWidth = min(available, folderButton.intrinsicContentSize.width + 16)
        folderButton.frame = CGRect(x: 101, y: 12, width: titleWidth, height: 32)
        count.frame = CGRect(x: 109 + titleWidth, y: 20, width: max(0, available - titleWidth - 8), height: 18)
        count.isHidden = count.frame.width < count.intrinsicContentSize.width
        slider.frame = CGRect(x: w - 240, y: 18, width: 102, height: 20)
        subfolders.frame = CGRect(x: w - 124, y: 12, width: 34, height: 32)
        filter.frame = CGRect(x: w - 86, y: 12, width: 34, height: 32)
        sort.frame = CGRect(x: w - 48, y: 12, width: 34, height: 32)
        scroll.frame = CGRect(x: left, y: Style.header, width: bounds.width - left, height: bounds.height - Style.header)
        empty.frame = folder == nil ? bounds : scroll.frame
        detail.frame = bounds
        let center = detail.isHidden ? scroll.frame.midX : bounds.midX
        let bottomInset: CGFloat = detail.isHidden ? 24 : 90
        let noticeSize = CGSize(width: 380, height: 46)
        notice.frame = CGRect(x: center - noticeSize.width / 2, y: bounds.height - bottomInset - noticeSize.height,
                              width: noticeSize.width, height: noticeSize.height)
        spinner.frame = CGRect(x: bounds.midX - 8, y: 20, width: 16, height: 16)
    }

    @objc func choose() {
        presentPicker(.browse)
    }

    func goToFolder() {
        if let picker = presentedViewControllers?.first as? FolderPicker {
            picker.focusPath()
        } else {
            presentPicker(.jump)
        }
    }

    private func presentPicker(_ mode: FolderPicker.Mode) {
        guard view.window?.attachedSheet == nil else { return }
        grid.stopPreview()
        let start = folder?.url ?? FileManager.default.homeDirectoryForCurrentUser
        presentAsSheet(FolderPicker(at: start, mode: mode) { [weak self] in self?.browse($0) })
    }

    func openURL(_ url: URL) {
        guard url.isFileURL else { return }
        if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            browse(url)
        } else if Kind.identify(url) != nil {
            options.kind = nil
            browse(url.deletingLastPathComponent(), opening: Media.read(url))
        } else {
            alert("Choose a folder or a supported image or video.")
        }
    }

    private func alert(_ message: String, title: String = "Couldn’t open item") {
        guard let window = view.window else { return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.beginSheetModal(for: window)
    }

    private func browse(_ url: URL, via move: Navigation.Move = .open, opening file: Media? = nil) {
        grid.stopPreview()
        scan?.cancel()
        if let file { showBeforeListing(file) } else { spinner.startAnimation(nil) }
        let task = Task.detached(priority: .userInitiated) { [recursive = includeSubfolders] in
            let directory = url.standardizedFileURL
            let monitor = FolderMonitor(directory, recursive: recursive)
            return (try Folder.scan(directory, recursive: recursive), monitor)
        }
        scan = task
        Task { [self] in
            let result = await task.result
            guard !task.isCancelled else { return }
            scan = nil
            spinner.stopAnimation(nil)
            switch result {
            case .failure(let error):
                alert(error.localizedDescription)
                includeSubfolders = self.folder?.recursive ?? false
                if opened != nil { restoreGrid() }
            case .success(let (folder, watcher)):
                opened = file
                if file == nil { dismissDetail() }
                navigation.visit(folder.url, via: move)
                self.folder = folder
                monitor = watcher
                watcher?.start { [weak self, weak watcher] updated in
                    guard let self, let watcher, self.monitor === watcher else { return }
                    if self.folder?.directories != updated.directories { self.sidebar.update(updated) }
                    self.folder = updated
                    // A local file move applies the latest snapshot when it finishes.
                    if !self.changingFiles { self.refresh(live: true) }
                }
                thumbnails.cancelAll()
                sidebar.update(folder)
                sidebar.isHidden = !sidebarVisible
                header.isHidden = false
                toggle.isHidden = false
                open.isHidden = false
                back.isEnabled = !navigation.back.isEmpty
                forward.isEnabled = !navigation.forward.isEmpty
                up.isEnabled = folder.url.path != "/"
                folderButton.title = folder.url.lastPathComponent + " "
                folderButton.toolTip = folder.url.path
                refresh()
            }
        }
    }

    // Listing and sorting a folder of 50,000 files takes most of a second. Show the file
    // that was asked for right away, as a list of one, and let refresh fill in the rest.
    private func showBeforeListing(_ file: Media) {
        sorting?.cancel()
        spinner.stopAnimation(nil)
        opened = file
        files = [file]
        grid.deselectAll(nil)
        grid.reloadData()
        showDetail(0)
    }

    // The file's folder can't be listed. Go back to the previous one, still in memory.
    private func restoreGrid() {
        opened = nil
        dismissDetail()
        files = []
        grid.reloadData()
        refresh()
    }

    private func refresh(live: Bool = false) {
        // While a scan for an opened file is running, `folder` is still the previous one.
        guard let folder, opened == nil || scan == nil else { return }
        sorting?.cancel()
        // Downloads also receives unrelated files. Compare the filtered results off
        // the main thread so those events never disturb the grid or a hover preview.
        let previous = live && opened == nil ? files : nil
        let task = Task.detached(priority: .userInitiated) { [options, opened] () -> ([Media], Int?)? in
            let sorted = options.apply(to: folder.files)
            if sorted == previous { return nil }
            // Names are far cheaper to compare than URLs, but can repeat across subfolders.
            return (sorted, opened.flatMap { file in
                sorted.firstIndex { $0.name == file.name && $0.url.standardizedFileURL == file.url.standardizedFileURL }
            })
        }
        sorting = task
        Task {
            guard let (sorted, openedIndex) = await task.value, !task.isCancelled else { return }
            let revealing = opened != nil
            opened = nil
            // Track the open item by URL so an insertion before it never restarts playback.
            var next: Int?
            if let focused {
                next = openedIndex ?? (live ? sorted.firstIndex { $0.url == files[focused].url } : nil)
            }
            let edited = next.map { !sorted[$0].hasSameContent(as: files[focused!]) } ?? false
            if next == nil { dismissDetail() }
            let selection = grid.selectionIndexPaths.first.map { files[$0.item].url }
            let origin = scroll.contentView.bounds.origin
            grid.stopPreview()
            files = sorted
            // Reload before any layout. A pending pass would ask for items of the old, longer list.
            grid.deselectAll(nil)
            grid.reloadData()
            if let next {
                focused = next
                detail.updatePosition(index: next, total: files.count)
                if edited { detail.reload(files[next]) }
                detail.upcoming = upcoming(from: next)
            }
            count.stringValue = "\(files.count.formatted()) \(files.count == 1 ? "item" : "items")"
            filter.active = options.kind != nil
            empty.isHidden = true
            if files.isEmpty {
                if let kind = options.kind {
                    empty.show("No \(kind.rawValue.lowercased())", "Choose All Media in the filter to see other files.")
                } else {
                    empty.show("No media here", folder.recursive ? "The folders inside have no media either."
                        : "Explore or include subfolders, or open another folder.")
                }
            }
            view.needsLayout = true
            view.layoutSubtreeIfNeeded()
            if live {
                grid.layoutSubtreeIfNeeded()
                grid.scroll(origin)
                if let selection, let index = files.firstIndex(where: { $0.url == selection }) {
                    grid.selectionIndexPaths = [IndexPath(item: index, section: 0)]
                }
            } else {
                grid.scroll(.zero)
                if focused == nil { view.window?.makeFirstResponder(grid) }
            }
            // Escape can close the opened file before its folder is listed. Keep it selected.
            if revealing, focused == nil, let openedIndex {
                let path = IndexPath(item: openedIndex, section: 0)
                grid.selectionIndexPaths = [path]
                grid.scrollToItems(at: [path], scrollPosition: .centeredVertically)
            }
        }
    }

    @objc func toggleSidebar() {
        guard folder != nil, focused == nil else { return }
        sidebarVisible.toggle()
        sidebar.isHidden = !sidebarVisible
        view.needsLayout = true
    }

    @objc func toggleSubfolders(_ sender: Any?) {
        guard let folder, focused == nil else { return }
        // Toggling again during a long scan cancels it.
        includeSubfolders.toggle()
        browse(folder.url, via: .reload)
    }

    func subfoldersItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Include Subfolders", action: #selector(toggleSubfolders(_:)), keyEquivalent: "s")
        item.keyEquivalentModifierMask = [.command, .shift]
        item.target = self
        return item
    }

    // Names can repeat across subfolders, so say where each file is: "Italy/Rome/IMG_0001.jpg".
    private func title(for file: Media) -> String {
        guard let folder, folder.recursive else { return file.name }
        return folder.relativePath(of: file.url) ?? file.name
    }

    func navigate(_ move: Navigation.Move) {
        let url = move == .back ? navigation.back.last : navigation.forward.last
        if let url { browse(url, via: move) }
    }

    @objc func parentFolder() {
        if let url = folder?.url, url.path != "/" { browse(url.deletingLastPathComponent()) }
    }

    @objc func reload() {
        if let folder { browse(folder.url, via: .reload) }
    }

    @objc private func resizeTiles() {
        let anchor = gridLayout.metrics.indices(grid.visibleRect).first
        gridLayout.target = slider.doubleValue
        if let anchor {
            grid.layoutSubtreeIfNeeded()
            grid.scrollToItems(at: [IndexPath(item: anchor, section: 0)], scrollPosition: .top)
        }
    }

    private func pathMenu() {
        guard var url = folder?.url else { return }
        let menu = NSMenu()
        while true {
            let path = url
            menu.add(path.lastPathComponent, checked: path == folder?.url) { [weak self] in self?.browse(path) }
            if url.path == "/" { break }
            url.deleteLastPathComponent()
        }
        menu.present(folderButton)
    }

    private func sortMenu() {
        let menu = NSMenu()
        for order in Ordering.allCases {
            menu.add(order.rawValue, checked: options.order == order) { [weak self] in
                self?.options.order = order
                self?.options.descending = [.modified, .created, .size].contains(order)
                self?.refresh()
            }
        }
        menu.addItem(.separator())
        for reverse in [false, true] {
            menu.add(reverse ? "Descending" : "Ascending", checked: options.descending == reverse) { [weak self] in
                self?.options.descending = reverse
                self?.refresh()
            }
        }
        menu.present(sort)
    }

    /// Only the choices that apply to the folder on screen.
    func starterMenu() -> NSMenu {
        let menu = NSMenu()
        let saved = starter.url
        if let folder, folder.url.path != saved?.path {
            menu.addItem(ActionItem("Make “\(folder.url.lastPathComponent)” My Starter Folder") { [weak self] in
                self?.setStarter(folder.url)
            })
            if let saved {
                menu.addItem(ActionItem("Go to Starter Folder “\(saved.lastPathComponent)”") { [weak self] in self?.browse(saved) })
            }
        }
        if saved != nil {
            if !menu.items.isEmpty { menu.addItem(.separator()) }
            menu.addItem(ActionItem("Remove Starter Folder") { [weak self] in self?.setStarter(nil) })
        }
        return menu
    }

    private func setStarter(_ url: URL?) {
        starter.url = url
        sidebar.starter = url
    }

    /// At launch, stay on the welcome screen if the folder is gone or its drive is unplugged.
    /// Keep the choice, since the drive may be back next time.
    func openStarterFolder() {
        guard let url = starter.url else { return }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            browse(url)
        } else {
            empty.note.stringValue = "Your starter folder “\(url.lastPathComponent)” isn’t available right now"
        }
    }

    private func filterMenu() {
        let menu = NSMenu()
        for kind: Kind? in [nil, .image, .video] {
            menu.add(kind?.rawValue ?? "All Media", checked: options.kind == kind) { [weak self] in
                self?.options.kind = kind
                self?.refresh()
            }
        }
        menu.present(filter)
    }

    private func showDetail(_ index: Int) {
        guard files.indices.contains(index) else { return }
        grid.stopPreview()
        scroll.isHidden = true
        focused = index
        let file = files[index]
        detail.show(file, title: title(for: file), index: index, total: files.count, placeholder: thumbnails.cached(file)?.image)
        detail.upcoming = upcoming(from: index)
        view.needsLayout = true
        view.window?.makeFirstResponder(nil)
    }

    private func upcoming(from index: Int) -> Media? {
        files.indices.contains(index + direction) ? files[index + direction] : nil
    }

    private func step(_ delta: Int) {
        guard let focused else { return }
        direction = delta
        showDetail(focused + delta)
    }

    private func dismissDetail() {
        guard let index = focused else { return }
        detail.finish()
        direction = 1
        scroll.isHidden = false
        view.needsLayout = true
        focused = nil
        let path = IndexPath(item: index, section: 0)
        grid.selectionIndexPaths = [path]
        if !grid.visibleRect.contains(gridLayout.metrics.frame(index)) {
            grid.scrollToItems(at: [path], scrollPosition: .centeredVertically)
        }
        view.window?.makeFirstResponder(grid)
    }

    func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command, event.specialKey == .delete || event.specialKey == .backspace {
            // Holding Delete must never trash a sequence of neighboring photos.
            if !event.isARepeat { moveToTrash(nil) }
            return true
        }
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
              let key = event.charactersIgnoringModifiers else { return false }
        if focused != nil {
            switch key {
            case "\u{1B}", "\r": dismissDetail()
            case "\u{F702}": step(-1)
            case "\u{F703}": step(1)
            case "z": detail.toggleZoom()
            case " ": detail.togglePlayback()
            default: return false
            }
        } else if key == "\r" && folder == nil {
            choose()
        } else { return false }
        return true
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { files.count }

    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let tile = collectionView.makeItem(withIdentifier: Tile.reuseID, for: indexPath) as! Tile
        let file = files[indexPath.item]
        tile.bind(file, title: title(for: file), queue: thumbnails)
        return tile
    }

    func collectionView(_ collectionView: NSCollectionView, willDisplay item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath) {
        (item as? Tile)?.start(side: gridLayout.metrics.side)
    }

    func collectionView(_ collectionView: NSCollectionView, didEndDisplaying item: NSCollectionViewItem, forRepresentedObjectAt indexPath: IndexPath) {
        (item as? Tile)?.stop()
    }
}

extension Browser: NSMenuItemValidation {
    private var currentFile: Media? {
        guard let index = focused ?? grid.selectionIndexPaths.first?.item,
              files.indices.contains(index) else { return nil }
        return files[index]
    }

    private var canChangeFiles: Bool {
        !changingFiles && scan == nil && opened == nil && view.window?.attachedSheet == nil
    }

    func trashItem(for file: Media? = nil) -> NSMenuItem {
        let backspace = String(UnicodeScalar(NSBackspaceCharacter)!)
        let item = NSMenuItem(title: "Move to Trash", action: #selector(moveToTrash(_:)), keyEquivalent: backspace)
        item.target = self
        if let file {
            item.image = symbol("trash")
            item.representedObject = file
        }
        return item
    }

    func undoTrashItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Undo Move to Trash", action: #selector(undoTrash(_:)), keyEquivalent: "z")
        item.target = self
        return item
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(moveToTrash(_:)): return canChangeFiles && currentFile != nil
        case #selector(toggleSubfolders(_:)):
            menuItem.state = includeSubfolders ? .on : .off
            return folder != nil && focused == nil
        case #selector(undoTrash(_:)): return canChangeFiles && !trashHistory.isEmpty
        default: return true
        }
    }

    @objc func moveToTrash(_ sender: NSMenuItem?) {
        guard canChangeFiles, let file = currentFile else { return }
        // A live refresh can reorder the grid while a context menu is open.
        if let clicked = sender?.representedObject as? Media, clicked != file { return }
        grid.stopPreview()
        changingFiles = true
        Task {
            defer { finishFileChange() }
            do {
                let entry = try await TrashEntry.move(file)
                if currentFile == file { advancePastSelection() }
                folder?.files.removeAll { $0.url == file.url }
                if let entry {
                    trashHistory.append(entry)
                    notice.show(file.name)
                } else {
                    notice.dismiss()
                    alert("Use Finder to put the file back from Trash.", title: "Moved to Trash")
                }
            } catch {
                alert(error.localizedDescription, title: "Couldn’t move “\(file.name)” to Trash")
            }
        }
    }

    // Keep culling in the same view, falling back to the previous item at the end.
    private func advancePastSelection() {
        guard let index = focused ?? grid.selectionIndexPaths.first?.item else { return }
        let next = index + 1 < files.count ? index + 1 : index - 1
        guard next >= 0 else { dismissDetail(); return }
        if focused != nil {
            showDetail(next)
        } else {
            grid.selectionIndexPaths = [IndexPath(item: next, section: 0)]
        }
    }

    @objc func undoTrash(_ sender: Any?) {
        guard canChangeFiles, let entry = trashHistory.last else { return }
        changingFiles = true
        Task {
            defer { finishFileChange() }
            do {
                try await entry.restore()
                trashHistory.removeLast()
                notice.dismiss()
                let file = entry.file
                if folder?.relativePath(of: file.url) != nil,
                   folder?.files.contains(where: { $0.url == file.url }) == false {
                    folder?.files.append(file)
                }
            } catch CocoaError.fileWriteFileExists {
                alert("Rename the newer file in Finder, then press ⌘Z again. The original is still in Trash.",
                      title: "“\(entry.file.name)” already exists")
            } catch {
                alert(error.localizedDescription, title: "Couldn’t restore “\(entry.file.name)”")
            }
        }
    }

    private func finishFileChange() {
        changingFiles = false
        refresh(live: true)
    }
}

final class ActionItem: NSMenuItem {
    private let handler: () -> Void
    init(_ title: String, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: key)
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func invoke() { handler() }
}

extension NSMenu {
    func add(_ title: String, checked: Bool, action: @escaping () -> Void) {
        let item = ActionItem(title, handler: action)
        item.state = checked ? .on : .off
        addItem(item)
    }
    func present(_ button: NSButton) {
        popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.maxY + 3), in: button)
    }
}
