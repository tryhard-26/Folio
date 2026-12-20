import AppKit
import SwiftUI

@MainActor
final class ContextMenuBridge: NSObject {
    static let shared = ContextMenuBridge()

    weak var activeStore: FolioStore?

    func makeNSMenu(for item: MediaItem, store: FolioStore) -> NSMenu {
        self.activeStore = store
        let menu = NSMenu(title: item.name)

        func add(_ title: String, action: Selector, key: String = "", modifiers: NSEvent.ModifierFlags = []) {
            let mi = NSMenuItem(title: title, action: action, keyEquivalent: key)
            mi.keyEquivalentModifierMask = modifiers
            mi.representedObject = item.path
            mi.target = self
            menu.addItem(mi)
        }

        add(item.kind == .folder ? "Open Folder" : "Open in Fullscreen", action: #selector(openFullscreen(_:)))
        add("View Properties & Metadata", action: #selector(viewProperties(_:)), key: "i", modifiers: [.command])
        add("Open With Default App", action: #selector(openDefault(_:)))

        menu.addItem(.separator())

        if item.kind == .image {
            add("Rotate Left", action: #selector(rotateLeft(_:)))
            add("Rotate Right", action: #selector(rotateRight(_:)))
            add("Set as Desktop Wallpaper", action: #selector(setWallpaper(_:)))
            menu.addItem(.separator())
        }

        add("Start Slideshow", action: #selector(startSlideshow(_:)))

        menu.addItem(.separator())

        add("Copy File", action: #selector(copyFile(_:)), key: "c", modifiers: [.command])
        add("Copy Path", action: #selector(copyPath(_:)), key: "c", modifiers: [.command, .option])
        add("Reveal in Finder", action: #selector(revealInFinder(_:)), key: "r", modifiers: [.command, .shift])
        add("Duplicate", action: #selector(duplicate(_:)))

        menu.addItem(.separator())

        add("Move to Trash", action: #selector(moveToTrash(_:)))

        return menu
    }

    @objc private func openFullscreen(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        activeStore?.enterFullscreen(path: path)
    }

    @objc private func viewProperties(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        activeStore?.inspectItem(path: path)
    }

    @objc private func openDefault(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        activeStore?.openWithDefaultApp(path: path)
    }

    @objc private func rotateLeft(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        activeStore?.select(path: path)
        activeStore?.rotateSelected(by: -90)
    }

    @objc private func rotateRight(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        activeStore?.select(path: path)
        activeStore?.rotateSelected(by: 90)
    }

    @objc private func setWallpaper(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        activeStore?.setAsDesktopWallpaper(path: path)
    }

    @objc private func startSlideshow(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        activeStore?.select(path: path)
        activeStore?.startSlideshow()
    }

    @objc private func copyFile(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        activeStore?.copyFile(path: path)
    }

    @objc private func copyPath(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        activeStore?.copyPath(path: path)
    }

    @objc private func revealInFinder(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        activeStore?.revealInFinder(path: path)
    }

    @objc private func duplicate(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        activeStore?.duplicateItem(path: path)
    }

    @objc private func moveToTrash(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        activeStore?.trashItem(path: path)
    }
}

struct MediaItemContextMenu: View {
    let item: MediaItem
    @ObservedObject var store: FolioStore

    var body: some View {
        Button(item.kind == .folder ? "Open Folder" : "Open in Fullscreen") { store.enterFullscreen(path: item.path) }
        Button("View Properties & Metadata") { store.inspectItem(path: item.path) }
        Button("Open With Default App") { store.openWithDefaultApp(path: item.path) }

        Divider()

        if item.kind == .image {
            Button("Rotate Left") {
                store.select(path: item.path)
                store.rotateSelected(by: -90)
            }
            Button("Rotate Right") {
                store.select(path: item.path)
                store.rotateSelected(by: 90)
            }
            Button("Set as Desktop Wallpaper") { store.setAsDesktopWallpaper(path: item.path) }
            Divider()
        }

        Button("Start Slideshow") {
            store.select(path: item.path)
            store.startSlideshow()
        }

        Divider()

        Button("Copy File") { store.copyFile(path: item.path) }
        Button("Copy Path") { store.copyPath(path: item.path) }
        Button("Reveal in Finder") { store.revealInFinder(path: item.path) }
        Button("Duplicate") { store.duplicateItem(path: item.path) }

        Divider()

        Button("Move to Trash", role: .destructive) { store.trashItem(path: item.path) }
    }
}
