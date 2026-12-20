import AppKit
import SwiftUI

struct MediaListView: NSViewRepresentable {
    @ObservedObject var store: FolioStore

    func makeCoordinator() -> Coordinator {
        Coordinator(store: store)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = .windowBackgroundColor

        let tableView = FolioTableView()
        tableView.usesAlternatingRowBackgroundColors = false
        tableView.rowHeight = 32
        tableView.intercellSpacing = NSSize(width: 8, height: 0)
        tableView.style = .inset
        tableView.allowsMultipleSelection = false
        tableView.allowsEmptySelection = false
        tableView.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle

        let nameCol = NSTableColumn(identifier: .init("name"))
        nameCol.title = "Name"
        nameCol.minWidth = 200
        nameCol.width = 400
        nameCol.resizingMask = .autoresizingMask

        let kindCol = NSTableColumn(identifier: .init("kind"))
        kindCol.title = "Kind"
        kindCol.width = 96
        kindCol.minWidth = 70

        let sizeCol = NSTableColumn(identifier: .init("size"))
        sizeCol.title = "Size"
        sizeCol.width = 88
        sizeCol.minWidth = 70

        let dateCol = NSTableColumn(identifier: .init("modified"))
        dateCol.title = "Date Modified"
        dateCol.width = 160
        dateCol.minWidth = 120

        tableView.addTableColumn(nameCol)
        tableView.addTableColumn(kindCol)
        tableView.addTableColumn(sizeCol)
        tableView.addTableColumn(dateCol)

        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator
        tableView.target = context.coordinator
        tableView.doubleAction = #selector(Coordinator.handleDoubleClick)
        tableView.onContextMenuForRow = { [weak coordinator = context.coordinator] row in
            coordinator?.contextMenu(for: row)
        }

        scrollView.documentView = tableView
        context.coordinator.tableView = tableView
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.sync(with: store)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        let store: FolioStore
        weak var tableView: NSTableView?

        private var renderedPaths: [String] = []
        private var lastSelectedPath: String? = nil
        private var isSyncingSelection = false

        private static let dateFormatter: DateFormatter = {
            let f = DateFormatter()
            f.dateStyle = .medium
            f.timeStyle = .short
            return f
        }()

        init(store: FolioStore) {
            self.store = store
        }

        func sync(with store: FolioStore) {
            guard let tableView else { return }

            let newPaths = store.visibleItems.map(\.path)
            let itemsChanged = (newPaths != renderedPaths)
            if itemsChanged {
                renderedPaths = newPaths
                tableView.reloadData()
            }

            if itemsChanged || store.selectedPath != lastSelectedPath {
                lastSelectedPath = store.selectedPath
                syncSelectionToTable()
            }
        }

        private func syncSelectionToTable() {
            guard let tableView else { return }
            isSyncingSelection = true
            defer { isSyncingSelection = false }

            guard let idx = store.selectedIndex else {
                tableView.deselectAll(nil)
                return
            }

            if tableView.selectedRow != idx {
                tableView.selectRowIndexes(IndexSet(integer: idx), byExtendingSelection: false)
            }
            tableView.scrollRowToVisible(idx)
        }

        @objc func handleDoubleClick() {
            guard let tableView else { return }
            let row = tableView.clickedRow
            guard row >= 0, store.visibleItems.indices.contains(row) else { return }
            store.select(index: row)
            store.enterFullscreen()
        }

        func contextMenu(for row: Int) -> NSMenu? {
            guard row >= 0, store.visibleItems.indices.contains(row) else { return nil }
            let item = store.visibleItems[row]
            store.select(path: item.path)
            return ContextMenuBridge.shared.makeNSMenu(for: item, store: store)
        }

        func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
            switch tableColumn.identifier.rawValue {
            case "name": store.setSort(field: .name)
            case "kind": store.setSort(field: .kind)
            case "size": store.setSort(field: .size)
            case "modified": store.setSort(field: .dateModified)
            default: break
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int {
            store.visibleItems.count
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            guard store.visibleItems.indices.contains(row), let colId = tableColumn?.identifier else {
                return nil
            }
            let item = store.visibleItems[row]

            switch colId.rawValue {
            case "name":
                let id = NSUserInterfaceItemIdentifier("NameCell")
                let cell = (tableView.makeView(withIdentifier: id, owner: self) as? MediaListNameCell)
                    ?? MediaListNameCell(identifier: id)
                cell.configure(item: item, loader: store.thumbnailLoader)
                return cell

            case "kind":
                let ext = item.extension.uppercased()
                let label: String
                switch item.kind {
                case .folder: label = "Folder"
                case .image: label = ext.isEmpty ? "Image" : ext
                case .video: label = ext.isEmpty ? "Video" : ext
                case .audio: label = ext.isEmpty ? "Audio" : ext
                }
                return makeTextCell(tableView: tableView, id: "KindCell", text: label, alignment: .left, secondary: true)

            case "size":
                let text = item.kind == .folder
                    ? "—"
                    : ByteCountFormatter.string(fromByteCount: Int64(item.sizeBytes), countStyle: .file)
                return makeTextCell(tableView: tableView, id: "SizeCell", text: text, alignment: .right, secondary: true)

            case "modified":
                let text = item.modifiedUnix > 0
                    ? Self.dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(item.modifiedUnix)))
                    : "—"
                return makeTextCell(tableView: tableView, id: "DateCell", text: text, alignment: .left, secondary: true)

            default:
                return nil
            }
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !isSyncingSelection, let tableView else { return }
            let row = tableView.selectedRow
            guard row >= 0, store.visibleItems.indices.contains(row) else { return }
            let path = store.visibleItems[row].path
            lastSelectedPath = path
            store.select(path: path)
        }

        private func makeTextCell(
            tableView: NSTableView,
            id: String,
            text: String,
            alignment: NSTextAlignment,
            secondary: Bool
        ) -> NSTableCellView {
            let identifier = NSUserInterfaceItemIdentifier(id)
            if let existing = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
                existing.textField?.stringValue = text
                return existing
            }
            let cell = NSTableCellView()
            cell.identifier = identifier
            let tf = NSTextField(labelWithString: text)
            tf.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)
            tf.textColor = secondary ? .secondaryLabelColor : .labelColor
            tf.alignment = alignment
            tf.lineBreakMode = .byTruncatingTail
            tf.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(tf)
            cell.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell
        }
    }
}

final class FolioTableView: NSTableView {
    var onContextMenuForRow: ((Int) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        let row = self.row(at: point)
        if row >= 0 {
            return onContextMenuForRow?(row)
        }
        return nil
    }

    override func keyDown(with event: NSEvent) {
        // Handled by central local key monitor
    }
}

final class MediaListNameCell: NSTableCellView {
    private let thumbView = NSImageView()
    private let titleField = NSTextField(labelWithString: "")
    private var loadTask: Task<Void, Never>?
    private var currentPath: String = ""

    init(identifier: NSUserInterfaceItemIdentifier) {
        super.init(frame: .zero)
        self.identifier = identifier

        thumbView.wantsLayer = true
        thumbView.layer?.cornerRadius = 3
        thumbView.layer?.masksToBounds = true
        thumbView.imageScaling = .scaleProportionallyUpOrDown
        thumbView.translatesAutoresizingMaskIntoConstraints = false

        titleField.font = NSFont.systemFont(ofSize: 13)
        titleField.textColor = .labelColor
        titleField.lineBreakMode = .byTruncatingMiddle
        titleField.translatesAutoresizingMaskIntoConstraints = false

        addSubview(thumbView)
        addSubview(titleField)
        self.textField = titleField

        NSLayoutConstraint.activate([
            thumbView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            thumbView.centerYAnchor.constraint(equalTo: centerYAnchor),
            thumbView.widthAnchor.constraint(equalToConstant: 24),
            thumbView.heightAnchor.constraint(equalToConstant: 24),

            titleField.leadingAnchor.constraint(equalTo: thumbView.trailingAnchor, constant: 8),
            titleField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            titleField.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        loadTask = nil
        currentPath = ""
        thumbView.image = nil
    }

    func configure(item: MediaItem, loader: ThumbnailLoader) {
        loadTask?.cancel()
        currentPath = item.path
        titleField.stringValue = item.name

        if item.kind == .folder {
            thumbView.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: "Folder")
            thumbView.contentTintColor = .systemBlue
            return
        }
        thumbView.contentTintColor = nil

        if let cached = loader.cachedInMemory(for: item, maxPixelSize: 64) {
            thumbView.image = cached
            return
        }

        thumbView.image = placeholderSymbol(for: item.kind)
        let expectedPath = item.path
        loadTask = Task { [weak self] in
            let image = await loader.loadThumbnail(for: item, maxPixelSize: 64)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self, self.currentPath == expectedPath, let image else { return }
                self.thumbView.image = image
            }
        }
    }

    private func placeholderSymbol(for kind: MediaKind) -> NSImage? {
        let name: String
        switch kind {
        case .folder: name = "folder.fill"
        case .image: name = "photo"
        case .video: name = "film"
        case .audio: name = "music.note"
        }
        return NSImage(systemSymbolName: name, accessibilityDescription: nil)
    }
}
