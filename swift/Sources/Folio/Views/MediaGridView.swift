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
        layout.itemSize = NSSize(width: 164, height: 186)
        layout.minimumInteritemSpacing = 12
        layout.minimumLineSpacing = 14
        layout.sectionInset = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)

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
            coordinator?.updateColumnCount(for: width)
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
                updateColumnCount(for: width)
            }

            if itemsChanged || store.selectedPath != lastSelectedPath {
                lastSelectedPath = store.selectedPath
                syncSelectionToCollectionView()
            }
        }

        func updateColumnCount(for width: CGFloat) {
            guard let layout = collectionView?.collectionViewLayout as? NSCollectionViewFlowLayout else { return }
            let inset = layout.sectionInset.left + layout.sectionInset.right
            let available = max(1, width - inset)
            let itemW = layout.itemSize.width
            let spacing = layout.minimumInteritemSpacing
            let count = max(1, Int(floor((available + spacing) / (itemW + spacing))))
            if store.gridColumnCount != count {
                store.gridColumnCount = count
            }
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

            // Scroll only if item rect is outside visible rect, without sluggish animation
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
                cell.configure(item: item, loader: store.thumbnailLoader)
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

    override func layout() {
        super.layout()
        onLayoutWidthChanged?(bounds.width)
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2 {
            let point = convert(event.locationInWindow, from: nil)
            if let indexPath = indexPathForItem(at: point) {
                onDoubleClickItem?(indexPath)
            }
        }
    }

    // Let our central keyboard monitor handle navigation keys cleanly without system beep
    override func keyDown(with event: NSEvent) {
        // Handled by local event monitor in AppDelegate
    }
}

final class MediaGridCell: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("MediaGridCell")

    private let thumbContainer = NSView()
    private let thumbImageView = NSImageView()
    private let kindGlyphView = NSImageView()
    private let centerAudioGlyph = NSImageView()
    private let nameLabel = NSTextField(labelWithString: "")

    private var loadTask: Task<Void, Never>?
    private var currentPath: String = ""

    override func loadView() {
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 164, height: 186))
        root.wantsLayer = true

        thumbContainer.wantsLayer = true
        thumbContainer.layer?.cornerRadius = 4
        thumbContainer.layer?.masksToBounds = true
        thumbContainer.layer?.backgroundColor = NSColor.quaternaryLabelColor.withAlphaComponent(0.14).cgColor
        thumbContainer.translatesAutoresizingMaskIntoConstraints = false

        thumbImageView.imageScaling = .scaleProportionallyUpOrDown
        thumbImageView.imageAlignment = .alignCenter
        thumbImageView.translatesAutoresizingMaskIntoConstraints = false
        thumbImageView.wantsLayer = true

        kindGlyphView.translatesAutoresizingMaskIntoConstraints = false
        kindGlyphView.contentTintColor = NSColor.white.withAlphaComponent(0.92)
        kindGlyphView.isHidden = true

        centerAudioGlyph.translatesAutoresizingMaskIntoConstraints = false
        centerAudioGlyph.contentTintColor = .secondaryLabelColor
        centerAudioGlyph.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: "Audio")
        centerAudioGlyph.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 28, weight: .regular)
        centerAudioGlyph.isHidden = true

        nameLabel.font = NSFont.systemFont(ofSize: 11)
        nameLabel.textColor = .secondaryLabelColor
        nameLabel.lineBreakMode = .byTruncatingMiddle
        nameLabel.alignment = .center
        nameLabel.maximumNumberOfLines = 1
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        thumbContainer.addSubview(thumbImageView)
        thumbContainer.addSubview(centerAudioGlyph)
        thumbContainer.addSubview(kindGlyphView)
        root.addSubview(thumbContainer)
        root.addSubview(nameLabel)

        NSLayoutConstraint.activate([
            thumbContainer.topAnchor.constraint(equalTo: root.topAnchor, constant: 2),
            thumbContainer.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 2),
            thumbContainer.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -2),
            thumbContainer.heightAnchor.constraint(equalToConstant: 158),

            thumbImageView.topAnchor.constraint(equalTo: thumbContainer.topAnchor),
            thumbImageView.bottomAnchor.constraint(equalTo: thumbContainer.bottomAnchor),
            thumbImageView.leadingAnchor.constraint(equalTo: thumbContainer.leadingAnchor),
            thumbImageView.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor),

            centerAudioGlyph.centerXAnchor.constraint(equalTo: thumbContainer.centerXAnchor),
            centerAudioGlyph.centerYAnchor.constraint(equalTo: thumbContainer.centerYAnchor),

            kindGlyphView.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor, constant: -6),
            kindGlyphView.bottomAnchor.constraint(equalTo: thumbContainer.bottomAnchor, constant: -6),
            kindGlyphView.widthAnchor.constraint(equalToConstant: 14),
            kindGlyphView.heightAnchor.constraint(equalToConstant: 14),

            nameLabel.topAnchor.constraint(equalTo: thumbContainer.bottomAnchor, constant: 5),
            nameLabel.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 2),
            nameLabel.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -2)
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
        currentPath = ""
        thumbImageView.image = nil
        kindGlyphView.isHidden = true
        centerAudioGlyph.isHidden = true
        nameLabel.stringValue = ""
        updateSelectionAppearance()
    }

    func configure(item: MediaItem, loader: ThumbnailLoader) {
        loadTask?.cancel()
        currentPath = item.path
        nameLabel.stringValue = item.name

        kindGlyphView.isHidden = (item.kind != .video)
        if item.kind == .video {
            kindGlyphView.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: "Video")
            kindGlyphView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
        }

        if let cached = loader.cachedInMemory(for: item, maxPixelSize: 320) {
            thumbImageView.image = cached
            centerAudioGlyph.isHidden = true
        } else {
            thumbImageView.image = nil
            centerAudioGlyph.isHidden = (item.kind != .audio)

            let expectedPath = item.path
            loadTask = Task { [weak self] in
                let image = await loader.loadThumbnail(for: item, maxPixelSize: 320)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.currentPath == expectedPath else { return }
                    if let image {
                        self.thumbImageView.image = image
                        self.centerAudioGlyph.isHidden = true
                    } else if item.kind == .audio {
                        self.centerAudioGlyph.isHidden = false
                    }
                }
            }
        }

        updateSelectionAppearance()
    }

    private func updateSelectionAppearance() {
        if isSelected {
            thumbContainer.layer?.borderWidth = 2.5
            thumbContainer.layer?.borderColor = NSColor.controlAccentColor.cgColor
            nameLabel.textColor = .labelColor
            nameLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        } else {
            thumbContainer.layer?.borderWidth = 0
            thumbContainer.layer?.borderColor = nil
            nameLabel.textColor = .secondaryLabelColor
            nameLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        }
    }
}
