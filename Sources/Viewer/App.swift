import AppKit

@main
@MainActor
final class App: NSObject, NSApplicationDelegate {
    private static let windowFrameName = "Viewer"
    let browser = Browser()
    private let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1150, height: 760),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
    private var incoming: URL?
    private let launchedAt = Date()

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        app.appearance = NSAppearance(named: .darkAqua)
        let delegate = App()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        window.title = "Viewer"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        window.backgroundColor = Style.canvas
        window.minSize = NSSize(width: 710, height: 440)
        let size = window.frame.size
        window.contentViewController = browser
        window.setContentSize(size)
        // Center on first launch. AppKit restores just the window frame on later launches.
        window.center()
        window.setFrameAutosaveName(Self.windowFrameName)
        installMenu()
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .otherMouseDown]) { [weak self] event in
            guard let self, event.window === self.window, self.window.attachedSheet == nil else { return event }
            return self.browser.handleInput(event) ? nil : event
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if let incoming {
            browser.openURL(incoming)
        } else if let path = CommandLine.arguments.dropFirst().first, !path.hasPrefix("-") {
            browser.openURL(URL(fileURLWithPath: path))
        } else {
            browser.openStarterFolder()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if window.isVisible { browser.openURL(url) } else { incoming = url }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Finder normally reactivates the running process, even after the app is rebuilt.
        // Only switch builds on a deliberate reopen, never during a browsing session.
        let bundle = Bundle.main
        guard bundle.bundleURL.pathExtension == "app", let path = bundle.executablePath,
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let modified = attributes[.modificationDate] as? Date, modified > launchedAt else { return true }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: bundle.bundleURL, configuration: config) { replacement, _ in
            if replacement != nil { sender.terminate(nil) }
        }
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldSaveApplicationState(_ sender: NSApplication) -> Bool { false }
    func applicationShouldRestoreApplicationState(_ sender: NSApplication) -> Bool { false }

    private func installMenu() {
        let bar = NSMenu()
        func section(_ title: String) -> NSMenu {
            let menu = NSMenu(title: title)
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
            return menu
        }
        let app = section("Viewer")
        app.addItem(withTitle: "Hide Viewer", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Viewer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = section("File")
        file.addItem(ActionItem("Open Folder…", key: "o", handler: browser.choose))
        file.addItem(ActionItem("Reload Folder", key: "r", handler: browser.reload))
        file.addItem(.separator())
        file.addItem(browser.trashItem())
        file.addItem(.separator())
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = section("Edit")
        edit.addItem(browser.undoTrashItem())
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let view = section("View")
        view.addItem(ActionItem("Toggle Sidebar", key: "s", handler: browser.toggleSidebar))
        view.addItem(browser.subfoldersItem())
        view.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
            .keyEquivalentModifierMask = [.control, .command]
        let go = section("Go")
        go.addItem(ActionItem("Back", key: "[") { [browser] in browser.navigate(.back) })
        go.addItem(ActionItem("Forward", key: "]") { [browser] in browser.navigate(.forward) })
        go.addItem(ActionItem("Enclosing Folder", key: "\u{F700}", handler: browser.parentFolder))
        go.addItem(.separator())
        let jump = ActionItem("Go to Folder…", key: "g", handler: browser.goToFolder)
        jump.keyEquivalentModifierMask = [.command, .shift]
        go.addItem(jump)
        NSApp.mainMenu = bar
    }
}
