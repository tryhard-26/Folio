import AppKit
import SwiftUI

struct MediaGridView: NSViewRepresentable {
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

        let layout = FolioGridFlowLayout()
        layout.itemSize = NSSize(width: 248, height: 192)
        layout.minimumInteritemSpacing = 12
        layout.minimumLineSpacing = 14
        layout.sectionInset = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)

        let collectionView = FolioCollectionView()
        collectionView.collectionViewLayout = layout
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = false
        collectionView.allowsEmptySelection = false
        collectionView.backgroundColors = [.windowBackgroundColor]
        collectionView.register(MediaGridCell.self, forItemWithIdentifier: MediaGridCell.identifier)
        collectionView.dataSource = context.coordinator
        collectionView.delegate = context.coordinator
        collectionView.onDoubleClickItem = { [weak coordinator = context.coordinator] indexPath in
            coordinator?.handleDoubleClick(indexPath: indexPath)
        }
        collectionView.onLayoutWidthChanged = { [weak coordinator = context.coordinator] width in
            coordinator?.updateLayout(for: width)
        }
        collectionView.onContextMenuForIndexPath = { [weak coordinator = context.coordinator] indexPath in
            coordinator?.contextMenu(for: indexPath)
        }

        scrollView.documentView = collectionView
        context.coordinator.collectionView = collectionView
        context.coordinator.scrollView = scrollView
        return scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.sync(with: store)
    }

    @MainActor
    final class Coordinator: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate {
        let store: FolioStore
        weak var collectionView: FolioCollectionView?
        weak var scrollView: NSScrollView?

        private var renderedPaths: [String] = []
        private var lastSelectedPath: String? = nil
        private var lastLayoutWidth: CGFloat = 0
        private var lastTargetThumbWidth: Double = 0
        private var isSyncingSelection = false

        init(store: FolioStore) {
            self.store = store
        }

        func sync(with store: FolioStore) {
            guard let collectionView else { return }

            let newPaths = store.visibleItems.map(\.path)
            let itemsChanged = (newPaths != renderedPaths)
            if itemsChanged {
                renderedPaths = newPaths
                collectionView.reloadData()
            }

            if let width = scrollView?.contentView.bounds.width, width > 0 {
                updateLayout(for: width)
            }

            if itemsChanged || store.selectedPath != lastSelectedPath {
                lastSelectedPath = store.selectedPath
                syncSelectionToCollectionView()
            }
        }

        func updateLayout(for width: CGFloat) {
            guard width > 0, let layout = collectionView?.collectionViewLayout as? NSCollectionViewFlowLayout else { return }
            let inset = layout.sectionInset.left + layout.sectionInset.right
            let spacing = layout.minimumInteritemSpacing
            let available = max(1, width - inset)

            let targetWidth = CGFloat(store.gridThumbnailWidth)
            let columns = max(2, Int(round((available + spacing) / (targetWidth + spacing))))
            if store.gridColumnCount != columns {
                store.gridColumnCount = columns
            }

            if abs(width - lastLayoutWidth) > 2 || abs(store.gridThumbnailWidth - lastTargetThumbWidth) > 1 {
                lastLayoutWidth = width
                lastTargetThumbWidth = store.gridThumbnailWidth
                let itemW = floor((available - CGFloat(columns - 1) * spacing) / CGFloat(columns))
                let thumbH = floor(itemW * 0.66)
                let newSize = NSSize(width: max(100, itemW), height: max(92, thumbH + 28))
                if abs(layout.itemSize.width - newSize.width) > 1 || abs(layout.itemSize.height - newSize.height) > 1 {
                    layout.itemSize = newSize
                    layout.invalidateLayout()
                }
            }
        }

        func contextMenu(for indexPath: IndexPath) -> NSMenu? {
            guard store.visibleItems.indices.contains(indexPath.item) else { return nil }
            let item = store.visibleItems[indexPath.item]
            store.select(path: item.path)
            return ContextMenuBridge.shared.makeNSMenu(for: item, store: store)
        }

        private func syncSelectionToCollectionView() {
            guard let collectionView else { return }
            isSyncingSelection = true
            defer { isSyncingSelection = false }

            guard let idx = store.selectedIndex else {
                collectionView.deselectAll(nil)
                return
            }

            let target = IndexPath(item: idx, section: 0)
            if collectionView.selectionIndexPaths != [target] {
                collectionView.deselectAll(nil)
                collectionView.selectItems(at: [target], scrollPosition: [])
            }

            if let attrs = collectionView.layoutAttributesForItem(at: target) {
                let visible = collectionView.visibleRect
                if !visible.contains(attrs.frame) {
                    collectionView.scrollToVisible(attrs.frame.insetBy(dx: 0, dy: -12))
                }
            }
        }

        func handleDoubleClick(indexPath: IndexPath) {
            guard store.visibleItems.indices.contains(indexPath.item) else { return }
            store.select(index: indexPath.item)
            store.enterFullscreen()
        }

        func numberOfSections(in collectionView: NSCollectionView) -> Int {
            1
        }

        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
            store.visibleItems.count
        }

        func collectionView(
            _ collectionView: NSCollectionView,
            itemForRepresentedObjectAt indexPath: IndexPath
        ) -> NSCollectionViewItem {
            let cell = collectionView.makeItem(withIdentifier: MediaGridCell.identifier, for: indexPath) as! MediaGridCell
            if store.visibleItems.indices.contains(indexPath.item) {
                let item = store.visibleItems[indexPath.item]
                cell.configure(item: item, store: store)
            }
            return cell
        }

        func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
            guard !isSyncingSelection, let first = indexPaths.first else { return }
            if store.visibleItems.indices.contains(first.item) {
                let path = store.visibleItems[first.item].path
                lastSelectedPath = path
                store.select(path: path)
            }
        }
    }
}

final class FolioGridFlowLayout: NSCollectionViewFlowLayout {
    override func shouldInvalidateLayout(forBoundsChange newBounds: NSRect) -> Bool {
        true
    }
}

final class FolioCollectionView: NSCollectionView {
    var onDoubleClickItem: ((IndexPath) -> Void)?
    var onLayoutWidthChanged: ((CGFloat) -> Void)?
    var onContextMenuForIndexPath: ((IndexPath) -> NSMenu?)?

    override func layout() {
        super.layout()
        onLayoutWidthChanged?(bounds.width)
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2, let indexPath = indexPathForItem(at: point) {
            onDoubleClickItem?(indexPath)
            return
        }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        if let indexPath = indexPathForItem(at: point) {
            return onContextMenuForIndexPath?(indexPath)
        }
        return nil
    }

    override func keyDown(with event: NSEvent) {
        // Handled by central local key monitor
    }
}

final class MediaGridCell: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("MediaGridCell")

    private let thumbContainer = NSView()
    private let thumbLayerView = NSView()
    private let durationPill = NSView()
    private let durationLabel = NSTextField(labelWithString: "")
    private let centerAudioGlyph = NSImageView()
    private let namePill = NSView()
    private let nameLabel = NSTextField(labelWithString: "")

    private var loadTask: Task<Void, Never>?
    private var durationTask: Task<Void, Never>?
    private var currentPath: String = ""

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 248, height: 192))
        root.wantsLayer = true

        thumbContainer.wantsLayer = true
        thumbContainer.layer?.cornerRadius = 5
        thumbContainer.layer?.masksToBounds = true
        thumbContainer.layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.16).cgColor
        thumbContainer.translatesAutoresizingMaskIntoConstraints = false

        thumbLayerView.wantsLayer = true
        thumbLayerView.layer?.contentsGravity = .resizeAspectFill
        thumbLayerView.layer?.masksToBounds = true
        thumbLayerView.translatesAutoresizingMaskIntoConstraints = false

        durationPill.wantsLayer = true
        durationPill.layer?.cornerRadius = 3
        durationPill.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.62).cgColor
        durationPill.translatesAutoresizingMaskIntoConstraints = false
        durationPill.isHidden = true

        durationLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium)
        durationLabel.textColor = .white
        durationLabel.translatesAutoresizingMaskIntoConstraints = false
        durationPill.addSubview(durationLabel)

        centerAudioGlyph.translatesAutoresizingMaskIntoConstraints = false
        centerAudioGlyph.contentTintColor = .secondaryLabelColor
        centerAudioGlyph.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: "Audio")
        centerAudioGlyph.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 30, weight: .regular)
        centerAudioGlyph.isHidden = true

        namePill.wantsLayer = true
        namePill.layer?.cornerRadius = 4
        namePill.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = NSFont.systemFont(ofSize: 11.5)
        nameLabel.textColor = .secondaryLabelColor
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.alignment = .center
        nameLabel.maximumNumberOfLines = 1
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        namePill.addSubview(nameLabel)

        thumbContainer.addSubview(thumbLayerView)
        thumbContainer.addSubview(centerAudioGlyph)
        thumbContainer.addSubview(durationPill)
        root.addSubview(thumbContainer)
        root.addSubview(namePill)

        NSLayoutConstraint.activate([
            thumbContainer.topAnchor.constraint(equalTo: root.topAnchor),
            thumbContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            thumbContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            thumbContainer.bottomAnchor.constraint(equalTo: namePill.topAnchor, constant: -5),

            thumbLayerView.topAnchor.constraint(equalTo: thumbContainer.topAnchor),
            thumbLayerView.bottomAnchor.constraint(equalTo: thumbContainer.bottomAnchor),
            thumbLayerView.leadingAnchor.constraint(equalTo: thumbContainer.leadingAnchor),
            thumbLayerView.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor),

            centerAudioGlyph.centerXAnchor.constraint(equalTo: thumbContainer.centerXAnchor),
            centerAudioGlyph.centerYAnchor.constraint(equalTo: thumbContainer.centerYAnchor),

            durationPill.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor, constant: -6),
            durationPill.bottomAnchor.constraint(equalTo: thumbContainer.bottomAnchor, constant: -6),

            durationLabel.topAnchor.constraint(equalTo: durationPill.topAnchor, constant: 1.5),
            durationLabel.bottomAnchor.constraint(equalTo: durationPill.bottomAnchor, constant: -1.5),
            durationLabel.leadingAnchor.constraint(equalTo: durationPill.leadingAnchor, constant: 5),
            durationLabel.trailingAnchor.constraint(equalTo: durationPill.trailingAnchor, constant: -5),

            namePill.centerXAnchor.constraint(equalTo: root.centerXAnchor),
            namePill.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -1),
            namePill.widthAnchor.constraint(lessThanOrEqualTo: root.widthAnchor, constant: -4),
            namePill.heightAnchor.constraint(equalToConstant: 20),

            nameLabel.leadingAnchor.constraint(equalTo: namePill.leadingAnchor, constant: 7),
            nameLabel.trailingAnchor.constraint(equalTo: namePill.trailingAnchor, constant: -7),
            nameLabel.centerYAnchor.constraint(equalTo: namePill.centerYAnchor)
        ])

        self.view = root
    }

    override var isSelected: Bool {
        didSet {
            updateSelectionAppearance()
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        loadTask = nil
        durationTask?.cancel()
        durationTask = nil
        currentPath = ""
        thumbLayerView.layer?.contents = nil
        durationPill.isHidden = true
        durationLabel.stringValue = ""
        centerAudioGlyph.isHidden = true
        nameLabel.stringValue = ""
        updateSelectionAppearance()
    }

    @MainActor
    func configure(item: MediaItem, store: FolioStore) {
        loadTask?.cancel()
        durationTask?.cancel()
        currentPath = item.path
        nameLabel.stringValue = item.name

        let loader = store.thumbnailLoader
        let expectedPath = item.path

        if item.kind == .folder {
            durationPill.isHidden = true
            thumbLayerView.layer?.contents = nil
            centerAudioGlyph.image = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: "Folder")
            centerAudioGlyph.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 44, weight: .regular)
            centerAudioGlyph.contentTintColor = .systemBlue
            centerAudioGlyph.isHidden = false
            updateSelectionAppearance()
            return
        }

        centerAudioGlyph.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: "Audio")
        centerAudioGlyph.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 30, weight: .regular)
        centerAudioGlyph.contentTintColor = .secondaryLabelColor

        if item.kind == .video {
            if let cachedDur = store.cachedDuration(for: item.path) {
                durationLabel.stringValue = cachedDur
                durationPill.isHidden = false
            } else {
                durationPill.isHidden = true
                durationTask = Task { [weak self] in
                    if let dur = await store.loadDuration(for: item) {
                        guard !Task.isCancelled else { return }
                        if let self, self.currentPath == expectedPath {
                            self.durationLabel.stringValue = dur
                            self.durationPill.isHidden = false
                        }
                    }
                }
            }
        } else {
            durationPill.isHidden = true
        }

        if let cached = loader.cachedInMemory(for: item, maxPixelSize: 480) {
            setThumbnailImage(cached)
            centerAudioGlyph.isHidden = true
        } else {
            thumbLayerView.layer?.contents = nil
            centerAudioGlyph.isHidden = (item.kind != .audio)

            loadTask = Task { [weak self] in
                let image = await loader.loadThumbnail(for: item, maxPixelSize: 480)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.currentPath == expectedPath else { return }
                    if let image {
                        self.setThumbnailImage(image)
                        self.centerAudioGlyph.isHidden = true
                    } else if item.kind == .audio {
                        self.centerAudioGlyph.isHidden = false
                    }
                }
            }
        }

        updateSelectionAppearance()
    }

    private func setThumbnailImage(_ image: NSImage) {
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            thumbLayerView.layer?.contents = cg
        } else {
            thumbLayerView.layer?.contents = image
        }
    }

    private func updateSelectionAppearance() {
        if isSelected {
            thumbContainer.layer?.borderWidth = 2.5
            thumbContainer.layer?.borderColor = NSColor.controlAccentColor.cgColor
            namePill.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
            nameLabel.textColor = .white
            nameLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        } else {
            thumbContainer.layer?.borderWidth = 0
            thumbContainer.layer?.borderColor = nil
            namePill.layer?.backgroundColor = NSColor.clear.cgColor
            nameLabel.textColor = .secondaryLabelColor
            nameLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        }
    }
}
