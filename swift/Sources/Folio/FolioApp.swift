import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@main
struct FolioMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let store = FolioStore()
    private var window: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private var keyMonitor: Any?
    private var openRecentMenu: NSMenu?
    private var launchedWithExternalFiles = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        buildMainWindow()
        installKeyMonitor()

        store.$title
            .combineLatest(store.$selectedPath, store.$isFullscreen, store.$visibleItems)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.window?.title = self.store.windowTitle
            }
            .store(in: &cancellables)

        store.$recentFolders
            .receive(on: RunLoop.main)
            .sink { [weak self] folders in
                self?.rebuildRecentMenu(folders)
            }
            .store(in: &cancellables)

        // Check command-line arguments (skip executable path & Xcode/system flags)
        let cliPaths = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") && FileManager.default.fileExists(atPath: $0) }
        if !cliPaths.isEmpty {
            launchedWithExternalFiles = true
            store.open(paths: Array(cliPaths))
        } else if !launchedWithExternalFiles {
            store.restoreLastSessionIfAvailable()
        }

        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        let paths = urls.map(\.path)
        guard !paths.isEmpty else { return }
        launchedWithExternalFiles = true
        store.open(paths: paths)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let window {
            store.saveWindowFrame(window.frame)
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
    }

    func windowDidResize(_ notification: Notification) {
        guard let win = (notification.object as? NSWindow) ?? window else { return }
        store.saveWindowFrame(win.frame)
    }

    func windowDidMove(_ notification: Notification) {
        guard let win = (notification.object as? NSWindow) ?? window else { return }
        store.saveWindowFrame(win.frame)
    }

    private func buildMainWindow() {
        let initialFrame = store.savedWindowFrame() ?? NSRect(x: 0, y: 0, width: 1120, height: 740)
        let win = NSWindow(
            contentRect: initialFrame,
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        self.window = win
        win.title = "Folio"
        win.titleVisibility = .visible
        win.titlebarAppearsTransparent = false
        win.minSize = NSSize(width: 720, height: 440)
        win.collectionBehavior = [.fullScreenPrimary]

        let rootView = MainWindowView(
            store: store,
            onOpenFolder: { [weak self] in self?.openFolderPanel(nil) },
            onOpenFile: { [weak self] in self?.openFilePanel(nil) }
        )
        win.contentView = NSHostingView(rootView: rootView)

        if store.savedWindowFrame() == nil {
            win.center()
        }
        win.delegate = self
        win.makeKeyAndOrderFront(nil)
    }

    // MARK: - Keyboard Handling

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleKeyDown(event) ? nil : event
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> Bool {
        guard let window, window.isKeyWindow else { return false }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let keyCode = event.keyCode
        let isEditingText = (window.firstResponder is NSTextView)

        // Let Command shortcuts pass to the menu bar unless explicitly handled
        if flags.contains(.command) {
            return false
        }

        // Escape always exits search -> transport mode -> fullscreen
        if keyCode == 53 {
            if store.searchActive {
                store.endSearch(clearQuery: true)
                window.makeFirstResponder(window.contentView)
                return true
            }
            if store.transportMode {
                store.transportMode = false
                return true
            }
            if store.isFullscreen {
                store.exitFullscreen()
                return true
            }
            return false
        }

        if isEditingText {
            // Allow Up/Down arrow keys to move selection even while typing in search
            if keyCode == 126 {
                store.moveUp()
                return true
            }
            if keyCode == 125 {
                store.moveDown()
                return true
            }
            return false
        }

        guard store.hasSession else { return false }

        // Arrow keys
        switch keyCode {
        case 123: // Left
            if store.isFullscreen, let item = store.selectedItem, item.kind != .image {
                if store.transportMode || flags.contains(.shift) || flags.contains(.option) {
                    store.playbackSubject.send(.seekBy(-5))
                    return true
                }
            }
            store.stepPrevious()
            return true

        case 124: // Right
            if store.isFullscreen, let item = store.selectedItem, item.kind != .image {
                if store.transportMode || flags.contains(.shift) || flags.contains(.option) {
                    store.playbackSubject.send(.seekBy(5))
                    return true
                }
            }
            store.stepNext()
            return true

        case 126: // Up
            if store.isFullscreen, let item = store.selectedItem, item.kind != .image {
                store.playbackSubject.send(.adjustVolume(0.08))
                return true
            }
            if !store.isFullscreen {
                store.moveUp()
                return true
            }
            return false

        case 125: // Down
            if store.isFullscreen, let item = store.selectedItem, item.kind != .image {
                store.playbackSubject.send(.adjustVolume(-0.08))
                return true
            }
            if !store.isFullscreen {
                store.moveDown()
                return true
            }
            return false

        case 36, 76: // Return / Enter
            if store.isFullscreen {
                if let item = store.selectedItem, item.kind != .image {
                    store.playbackSubject.send(.togglePlayPause)
                } else {
                    store.playbackSubject.send(.resetZoom)
                }
            } else {
                store.enterFullscreen()
            }
            return true

        case 49: // Space
            if store.isFullscreen {
                if let item = store.selectedItem, item.kind != .image {
                    store.playbackSubject.send(.togglePlayPause)
                } else {
                    store.exitFullscreen()
                }
            } else {
                store.enterFullscreen()
            }
            return true

        case 115: // Home
            store.jumpFirst()
            return true

        case 119: // End
            store.jumpLast()
            return true

        default:
            break
        }

        // Character shortcuts
        guard let chars = event.charactersIgnoringModifiers, !chars.isEmpty else { return false }
        let lower = chars.lowercased()

        if store.isFullscreen {
            if let item = store.selectedItem, item.kind == .image {
                switch lower {
                case "+", "=":
                    store.playbackSubject.send(.zoomIn)
                    return true
                case "-":
                    store.playbackSubject.send(.zoomOut)
                    return true
                case "0":
                    store.playbackSubject.send(.resetZoom)
                    return true
                default:
                    break
                }
            } else {
                switch lower {
                case "t":
                    store.transportMode.toggle()
                    return true
                case "m":
                    store.playbackSubject.send(.toggleMute)
                    return true
                case "j":
                    store.playbackSubject.send(.seekBy(-10))
                    return true
                case "l":
                    store.playbackSubject.send(.seekBy(10))
                    return true
                case "k":
                    store.playbackSubject.send(.togglePlayPause)
                    return true
                default:
                    break
                }
            }
            return false
        }

        // Type-ahead filter in Grid/List when user types a printable character
        if flags.subtracting(.shift).isEmpty,
           let scalar = chars.unicodeScalars.first,
           CharacterSet.alphanumerics.contains(scalar) || chars == "." || chars == "-" || chars == "_" {
            store.beginSearch(initialCharacter: chars)
            return true
        }

        return false
    }

    // MARK: - Menu Bar

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Folio")
        appMenu.addItem(withTitle: "About Folio", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Folio", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Folio", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        // File menu
        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "File")
        fileMenu.addItem(makeItem("Open Folder…", action: #selector(openFolderPanel(_:)), key: "o", modifiers: [.command]))
        fileMenu.addItem(makeItem("Open File…", action: #selector(openFilePanel(_:)), key: "o", modifiers: [.command, .shift]))

        let recentItem = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu(title: "Open Recent")
        recentItem.submenu = recentMenu
        self.openRecentMenu = recentMenu
        fileMenu.addItem(recentItem)

        fileMenu.addItem(.separator())
        fileMenu.addItem(makeItem("Enclosing Folder", action: #selector(goToEnclosingFolder(_:)), key: String(UnicodeScalar(NSUpArrowFunctionKey)!), modifiers: [.command]))
        fileMenu.addItem(makeItem("Reveal in Finder", action: #selector(revealInFinder(_:)), key: "r", modifiers: [.command, .shift]))
        fileMenu.addItem(makeItem("Open With Default App", action: #selector(openWithDefaultApp(_:)), key: "", modifiers: []))
        fileMenu.addItem(makeItem("Copy File", action: #selector(copySelectedFile(_:)), key: "c", modifiers: [.command]))
        fileMenu.addItem(makeItem("Copy Path", action: #selector(copySelectedPath(_:)), key: "c", modifiers: [.command, .option]))
        fileMenu.addItem(makeItem("Duplicate", action: #selector(duplicateSelected(_:)), key: "d", modifiers: [.command]))
        fileMenu.addItem(.separator())
        fileMenu.addItem(makeItem("Move to Trash", action: #selector(trashSelected(_:)), key: "\u{8}", modifiers: [.command]))
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        mainMenu.addItem(fileItem)

        // Edit menu (for search field copy/paste/select all)
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())
        editMenu.addItem(makeItem("Filter…", action: #selector(focusFilter(_:)), key: "f", modifiers: [.command]))
        editItem.submenu = editMenu
        mainMenu.addItem(editItem)

        // View menu
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(makeItem("Grid", action: #selector(showGridView(_:)), key: "1", modifiers: [.command]))
        viewMenu.addItem(makeItem("List", action: #selector(showListView(_:)), key: "2", modifiers: [.command]))
        viewMenu.addItem(makeItem("Gallery", action: #selector(showGalleryView(_:)), key: "3", modifiers: [.command]))
        viewMenu.addItem(makeItem("Fullscreen Item", action: #selector(showFullscreenItem(_:)), key: "4", modifiers: [.command]))
        viewMenu.addItem(.separator())

        let sortItem = NSMenuItem(title: "Sort By", action: nil, keyEquivalent: "")
        let sortMenu = NSMenu(title: "Sort By")
        sortMenu.addItem(makeItem("Name", action: #selector(sortByName(_:)), key: "", modifiers: []))
        sortMenu.addItem(makeItem("Date Modified", action: #selector(sortByDate(_:)), key: "", modifiers: []))
        sortMenu.addItem(makeItem("Size", action: #selector(sortBySize(_:)), key: "", modifiers: []))
        sortMenu.addItem(makeItem("Kind", action: #selector(sortByKind(_:)), key: "", modifiers: []))
        sortMenu.addItem(.separator())
        sortMenu.addItem(makeItem("Ascending", action: #selector(sortAscending(_:)), key: "", modifiers: []))
        sortMenu.addItem(makeItem("Descending", action: #selector(sortDescending(_:)), key: "", modifiers: []))
        sortItem.submenu = sortMenu
        viewMenu.addItem(sortItem)

        viewMenu.addItem(.separator())
        viewMenu.addItem(makeItem("Zoom In", action: #selector(zoomIn(_:)), key: "+", modifiers: [.command]))
        viewMenu.addItem(makeItem("Zoom Out", action: #selector(zoomOut(_:)), key: "-", modifiers: [.command]))
        viewMenu.addItem(makeItem("Actual Size", action: #selector(resetZoom(_:)), key: "0", modifiers: [.command]))
        viewMenu.addItem(.separator())
        viewMenu.addItem(makeItem("Rotate Left", action: #selector(rotateLeft(_:)), key: "l", modifiers: [.command]))
        viewMenu.addItem(makeItem("Rotate Right", action: #selector(rotateRight(_:)), key: "r", modifiers: [.command]))
        viewMenu.addItem(makeItem("Start/Stop Slideshow", action: #selector(toggleSlideshow(_:)), key: "s", modifiers: [.command, .shift]))
        viewMenu.addItem(.separator())
        viewMenu.addItem(makeItem("Show Properties & Metadata", action: #selector(toggleInspector(_:)), key: "i", modifiers: [.command]))
        viewMenu.addItem(.separator())
        let fullWin = viewMenu.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullWin.keyEquivalentModifierMask = [.command, .control]
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        // Window menu
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowItem.submenu = windowMenu
        mainMenu.addItem(windowItem)

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
        rebuildRecentMenu(store.recentFolders)
    }

    private func makeItem(
        _ title: String,
        action: Selector,
        key: String,
        modifiers: NSEvent.ModifierFlags
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        item.target = self
        return item
    }

    private func rebuildRecentMenu(_ folders: [String]) {
        guard let menu = openRecentMenu else { return }
        menu.removeAllItems()
        if folders.isEmpty {
            let empty = NSMenuItem(title: "No Recent Folders", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
            return
        }
        for path in folders {
            let name = URL(fileURLWithPath: path).lastPathComponent
            let item = NSMenuItem(title: name, action: #selector(openRecentFolder(_:)), keyEquivalent: "")
            item.representedObject = path
            item.toolTip = path
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(makeItem("Clear Menu", action: #selector(clearRecentFolders(_:)), key: "", modifiers: []))
    }

    // MARK: - Actions

    @objc func openFolderPanel(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Open"
        if panel.runModal() == .OK, let url = panel.url {
            store.open(paths: [url.path])
        }
    }

    @objc func openFilePanel(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Open"
        if panel.runModal() == .OK {
            let paths = panel.urls.map(\.path)
            if !paths.isEmpty {
                store.open(paths: paths)
            }
        }
    }

    @objc func openRecentFolder(_ sender: NSMenuItem) {
        if let path = sender.representedObject as? String {
            store.open(paths: [path])
        }
    }

    @objc func clearRecentFolders(_ sender: Any?) {
        store.clearRecentFolders()
    }

    @objc func goToEnclosingFolder(_ sender: Any?) {
        store.goUp()
    }

    @objc func revealInFinder(_ sender: Any?) {
        store.revealSelectedInFinder()
    }

    @objc func copySelectedFile(_ sender: Any?) {
        if window?.firstResponder is NSTextView {
            NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: sender)
        } else {
            store.copySelectedFile()
        }
    }

    @objc func focusFilter(_ sender: Any?) {
        guard store.hasSession else { return }
        if store.isFullscreen {
            store.exitFullscreen()
        }
        store.beginSearch()
    }

    @objc func showGridView(_ sender: Any?) {
        store.switchBrowseMode(.grid)
    }

    @objc func showListView(_ sender: Any?) {
        store.switchBrowseMode(.list)
    }

    @objc func showGalleryView(_ sender: Any?) {
        store.switchBrowseMode(.gallery)
    }

    @objc func showFullscreenItem(_ sender: Any?) {
        store.enterFullscreen()
    }

    @objc func openWithDefaultApp(_ sender: Any?) {
        store.openWithDefaultApp()
    }

    @objc func copySelectedPath(_ sender: Any?) {
        store.copyPath()
    }

    @objc func duplicateSelected(_ sender: Any?) {
        store.duplicateItem()
    }

    @objc func trashSelected(_ sender: Any?) {
        store.trashItem()
    }

    @objc func rotateLeft(_ sender: Any?) {
        store.rotateSelected(by: -90)
    }

    @objc func rotateRight(_ sender: Any?) {
        store.rotateSelected(by: 90)
    }

    @objc func toggleSlideshow(_ sender: Any?) {
        store.toggleSlideshow()
    }

    @objc func sortByName(_ sender: Any?) {
        store.setSort(field: .name)
    }

    @objc func sortByDate(_ sender: Any?) {
        store.setSort(field: .dateModified)
    }

    @objc func sortBySize(_ sender: Any?) {
        store.setSort(field: .size)
    }

    @objc func sortByKind(_ sender: Any?) {
        store.setSort(field: .kind)
    }

    @objc func sortAscending(_ sender: Any?) {
        store.setSortDirection(.ascending)
    }

    @objc func sortDescending(_ sender: Any?) {
        store.setSortDirection(.descending)
    }

    @objc func zoomIn(_ sender: Any?) {
        store.playbackSubject.send(.zoomIn)
    }

    @objc func zoomOut(_ sender: Any?) {
        store.playbackSubject.send(.zoomOut)
    }

    @objc func resetZoom(_ sender: Any?) {
        store.playbackSubject.send(.resetZoom)
    }

    @objc func toggleInspector(_ sender: Any?) {
        store.toggleInspector()
    }
}
