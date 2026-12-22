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
    private let detail: Detail
    private let notice = TrashNotice()
    private var trashHistory = [[TrashEntry]]()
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
    private var sorting: Task<[Media]?, Never>?
    /// Which way the arrow keys last moved, so the viewer decodes the right neighbor early.
    private var direction = 1
    /// Select the requested file when its folder finishes loading, even if detail is closed.
    private var pendingReveal: Media?
    private var sidebarVisible = true
    private let starter: StarterFolder

    init(starter: StarterFolder = StarterFolder()) {
        self.starter = starter
        detail = Detail(defaults: starter.defaults)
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
        grid.allowsMultipleSelection = true
        // Finder moves the originals. Viewer only opens incoming drags from other apps.
        grid.setDraggingSourceOperationMask(.move, forLocal: false)
        grid.setDraggingSourceOperationMask([], forLocal: true)
        grid.register(Tile.self, forItemWithIdentifier: Tile.reuseID)
        grid.dataSource = self
        grid.delegate = self
        grid.show = { [weak self] in self?.showDetail($0) }
        grid.fileMenu = { [weak self] file in self?.fileMenu(for: file) }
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
        grid.stopHover()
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

    private func browse(_ url: URL, via move: Navigation.Move = .open, opening file: Media? = nil,
                        selecting selection: Media? = nil) {
        grid.stopHover()
        scan?.cancel()
        if let file {
            // Show the requested file immediately. The grid still belongs to the previous folder.
            sorting?.cancel()
            spinner.stopAnimation(nil)
            pendingReveal = file
            showDetail(file)
        } else {
            spinner.startAnimation(nil)
        }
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
                if pendingReveal != nil {
                    pendingReveal = nil
                    dismissDetail()
                    refresh(live: true)
                }
            case .success(let (folder, watcher)):
                pendingReveal = file ?? selection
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
                up.isEnabled = folder.parent != nil
                folderButton.title = folder.url.lastPathComponent + " "
                folderButton.toolTip = folder.url.path
                refresh()
            }
        }
    }

    private func refresh(live: Bool = false) {
        guard let folder, pendingReveal == nil || scan == nil else { return }
        sorting?.cancel()
        // Ignore unrelated changes in folders like Downloads without disturbing hover playback.
        let previous = live && pendingReveal == nil ? files : nil
        let task = Task.detached(priority: .userInitiated) { [options] in
            let sorted = options.apply(to: folder.files)
            return sorted == previous ? nil : sorted
        }
        sorting = task
        Task {
            guard let sorted = await task.value, !task.isCancelled else { return }
            // Both a Finder open and a live refresh attach the displayed file to its new position.
            let position = (detail.file ?? pendingReveal).flatMap { file in
                let url = file.url.standardizedFileURL
                return sorted.firstIndex { $0.name == file.name && $0.url.standardizedFileURL == url }
            }
            pendingReveal = nil
            if position == nil { dismissDetail() }
            // Keep every selected file that survives a live refresh, even if its row changes.
            let selection = live ? Set(grid.selectionIndexes.map { files[$0].url }) : []
            let origin = scroll.contentView.bounds.origin
            grid.stopHover()
            files = sorted
            // Reload before any layout. A pending pass would ask for items of the old, longer list.
            grid.deselectAll(nil)
            grid.reloadData()
            if let position, let displayed = detail.file {
                if !files[position].hasSameContent(as: displayed) { detail.reload(files[position]) }
                detail.updatePosition(index: position, total: files.count)
                detail.upcoming = upcoming(from: position)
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
                if !selection.isEmpty {
                    grid.selectionIndexes = IndexSet(files.indices.filter { selection.contains(files[$0].url) })
                }
            } else {
                grid.scroll(.zero)
                if detail.isHidden { view.window?.makeFirstResponder(grid) }
            }
            // Go to Folder and Escape during a Finder open both reveal the file in the grid.
            if detail.isHidden, let position {
                let path = IndexPath(item: position, section: 0)
                grid.selectionIndexPaths = [path]
                grid.scrollToItems(at: [path], scrollPosition: .centeredVertically)
            }
        }
    }

    @objc func toggleSidebar() {
        guard folder != nil, detail.isHidden else { return }
        sidebarVisible.toggle()
        sidebar.isHidden = !sidebarVisible
        view.needsLayout = true
    }

    @objc func toggleSubfolders(_ sender: Any?) {
        guard let folder, detail.isHidden else { return }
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
        if let parent = folder?.parent { browse(parent) }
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
        showDetail(files[index], at: index)
    }

    private func showDetail(_ file: Media, at index: Int? = nil) {
        grid.stopHover()
        scroll.isHidden = true
        let title = index == nil ? file.name : title(for: file)
        detail.show(file, title: title, index: index, total: files.count, placeholder: thumbnails.cached(file)?.image)
        detail.upcoming = index.flatMap { upcoming(from: $0) }
        view.needsLayout = true
        view.window?.makeFirstResponder(nil)
    }

    private func upcoming(from index: Int) -> Media? {
        files.indices.contains(index + direction) ? files[index + direction] : nil
    }

    private func step(_ delta: Int) {
        guard let focused = detail.index else { return }
        direction = delta
        showDetail(focused + delta)
    }

    private func dismissDetail() {
        guard !detail.isHidden else { return }
        let index = detail.index
        detail.finish()
        direction = 1
        scroll.isHidden = false
        view.needsLayout = true
        view.window?.makeFirstResponder(grid)
        guard let index else { return }
        let path = IndexPath(item: index, section: 0)
        grid.selectionIndexPaths = [path]
        if !grid.visibleRect.contains(gridLayout.metrics.frame(index)) {
            grid.scrollToItems(at: [path], scrollPosition: .centeredVertically)
        }
    }

    // AppKit numbers mouse buttons from zero, so physical buttons 4 and 5 are 3 and 4.
    private enum HistoryButton: Int { case back = 3, forward = 4 }

    func handleInput(_ event: NSEvent) -> Bool {
        if event.type == .otherMouseDown {
            guard let button = HistoryButton(rawValue: event.buttonNumber) else { return false }
            navigate(button == .back ? .back : .forward)
            return true
        }

        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if modifiers == .command, event.specialKey == .delete || event.specialKey == .backspace {
            // Holding Delete must never trash a sequence of neighboring photos.
            if !event.isARepeat { moveToTrash(nil) }
            return true
        }
        guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
              let key = event.charactersIgnoringModifiers else { return false }
        if !detail.isHidden {
            switch key {
            case "\u{1B}", "\r": dismissDetail()
            case "\u{F702}": step(-1)
            case "\u{F703}": step(1)
            case "z": detail.toggleZoom()
            case "i", "I":
                guard detail.file?.kind == .image else { return false }
                if !event.isARepeat { detail.toggleInfo() }
            case " ": detail.togglePlayback()
            default: return false
            }
        } else if key == "\r" && folder == nil {
            choose()
        } else { return false }
        return true
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { files.count }

    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> NSPasteboardWriting? {
        guard canChangeFiles else { return nil }
        return files[indexPath.item].url as NSURL
    }

    func collectionView(_ collectionView: NSCollectionView, draggingSession session: NSDraggingSession,
                        willBeginAt screenPoint: NSPoint, forItemsAt indexPaths: Set<IndexPath>) {
        grid.stopHover()
        session.draggingFormation = .stack
    }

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
    private var trashIndexes: IndexSet {
        // Selecting a sidebar folder must not target a previously selected photo for Trash.
        guard !sidebar.hasFocus else { return [] }
        if detail.isHidden { return grid.selectionIndexes }
        guard let index = detail.index, files.indices.contains(index) else { return [] }
        return IndexSet(integer: index)
    }

    private var trashTargets: [Media] { trashIndexes.map { files[$0] } }

    private func fileMenu(for file: Media) -> NSMenu {
        let menu = NSMenu()
        // Navigation follows the clicked file even when the selection spans several folders.
        if folder?.relativePath(of: file.url)?.contains("/") == true {
            let go = ActionItem("Go to Folder") { [weak self] in
                self?.browse(file.url.deletingLastPathComponent(), selecting: file)
            }
            go.image = symbol("folder")
            menu.addItem(go)
            menu.addItem(.separator())
        }
        menu.addItem(trashItem(for: trashTargets))
        return menu
    }

    private var canChangeFiles: Bool {
        !changingFiles && scan == nil && pendingReveal == nil && view.window?.attachedSheet == nil
    }

    func trashItem(for selection: [Media]? = nil) -> NSMenuItem {
        let backspace = String(UnicodeScalar(NSBackspaceCharacter)!)
        let item = NSMenuItem(title: "Move to Trash", action: #selector(moveToTrash(_:)), keyEquivalent: backspace)
        item.target = self
        if let selection {
            if selection.count > 1 { item.title = "Move \(selection.count.formatted()) Items to Trash" }
            item.image = symbol("trash")
            item.representedObject = selection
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
        case #selector(moveToTrash(_:)): return canChangeFiles && !trashIndexes.isEmpty
        case #selector(toggleSubfolders(_:)):
            menuItem.state = includeSubfolders ? .on : .off
            return folder != nil && detail.isHidden
        case #selector(undoTrash(_:)): return canChangeFiles && !trashHistory.isEmpty
        default: return true
        }
    }

    @objc func moveToTrash(_ sender: NSMenuItem?) {
        guard canChangeFiles else { return }
        let targets = trashTargets
        guard !targets.isEmpty else { return }
        // A live refresh can change the selection while a context menu is open.
        if let clicked = sender?.representedObject as? [Media], clicked != targets { return }
        grid.stopHover()
        changingFiles = true
        Task {
            defer { finishFileChange() }
            let (moved, entries, problems) = await TrashEntry.move(targets)
            // Advance for single-file culling. A batch leaves only unsuccessful items selected.
            if targets.count == 1, !moved.isEmpty, trashTargets == targets { advancePastSelection() }
            folder?.files.removeAll { moved.contains($0.url) }
            if !entries.isEmpty {
                trashHistory.append(entries)
                notice.show(entries)
            } else if !moved.isEmpty {
                notice.dismiss()
            }
            reportTrashProblems(problems)
        }
    }

    // Keep culling in the same view, falling back to the previous item at the end.
    private func advancePastSelection() {
        guard let index = trashIndexes.first else { return }
        let next = index + 1 < files.count ? index + 1 : index - 1
        guard next >= 0 else { dismissDetail(); return }
        if !detail.isHidden {
            showDetail(next)
        } else {
            grid.selectionIndexPaths = [IndexPath(item: next, section: 0)]
        }
    }

    @objc func undoTrash(_ sender: Any?) {
        guard canChangeFiles, let entries = trashHistory.popLast() else { return }
        changingFiles = true
        Task {
            defer { finishFileChange() }
            let (restored, remaining, problems) = await TrashEntry.restore(entries)
            // The watcher may already have seen some restores. Merge the whole batch once.
            if let folder {
                let present = Set(folder.files.map(\.url))
                let additions = restored.filter { !present.contains($0.url) && folder.relativePath(of: $0.url) != nil }
                self.folder?.files.append(contentsOf: additions)
            }
            if !remaining.isEmpty { trashHistory.append(remaining) }
            notice.dismiss()
            reportTrashProblems(problems)
        }
    }

    private func reportTrashProblems(_ problems: [String]) {
        guard !problems.isEmpty else { return }
        let visibleLimit = 3
        let title = problems.count == 1 ? "Trash" : "\(problems.count.formatted()) items need attention"
        alert(problems.prefix(visibleLimit).joined(separator: "\n\n"), title: title)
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
