import AppKit
import AVFoundation
import Combine
import Foundation

enum BrowseMode: String, Equatable {
    case grid
    case list
    case gallery
}

enum PlaybackAction {
    case togglePlayPause
    case seekBy(Double)
    case adjustVolume(Float)
    case toggleMute
    case zoomIn
    case zoomOut
    case resetZoom
}

@MainActor
final class FolioStore: ObservableObject {
    let engine: FolioEngine
    let thumbnailLoader: ThumbnailLoader
    let mediaDecoder: MediaDecoder

    @Published private(set) var rootPath: String = ""
    @Published private(set) var title: String = "Folio"
    @Published private(set) var allItems: [MediaItem] = []
    @Published private(set) var visibleItems: [MediaItem] = []
    @Published var selectedPath: String? = nil
    @Published var browseMode: BrowseMode = .grid
    @Published var isFullscreen: Bool = false
    @Published var showInspector: Bool = false
    @Published var sortField: SortField = .name
    @Published var sortDirection: SortDirection = .ascending

    @Published var searchActive: Bool = false
    @Published var searchQuery: String = ""
    @Published var transportMode: Bool = false
    let focusSearchSubject = PassthroughSubject<Void, Never>()

    @Published private(set) var recentFolders: [String] = []
    @Published private(set) var selectedMetadata: EnrichedMetadata? = nil
    @Published private(set) var errorMessage: String? = nil

    private var durationCache: [String: String] = [:]

    // Updated live by MediaGridView's NSCollectionView layout
    var gridColumnCount: Int = 5

    // Incrementing token used to trigger playback/zoom actions in FullscreenMediaView
    let playbackSubject = PassthroughSubject<PlaybackAction, Never>()

    private var metadataTask: Task<Void, Never>?
    private var selectionSaveTask: Task<Void, Never>?

    init() {
        let fm = FileManager.default
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Folio", isDirectory: true)
        let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("com.folio.app/thumbnails", isDirectory: true)

        self.engine = FolioEngine(
            appSupportDir: appSupport.path,
            cacheDir: caches.path
        )
        self.thumbnailLoader = ThumbnailLoader(engine: engine)
        self.mediaDecoder = MediaDecoder(engine: engine)
        self.recentFolders = engine.getRecentFolders()

        // Prune thumbnail cache in background (512 MB cap)
        let eng = self.engine
        Task.detached(priority: .background) {
            eng.pruneThumbnailCache(maxBytes: 512 * 1024 * 1024)
        }
    }

    var selectedIndex: Int? {
        guard let selectedPath else { return nil }
        return visibleItems.firstIndex(where: { $0.path == selectedPath })
    }

    var selectedItem: MediaItem? {
        guard let idx = selectedIndex, visibleItems.indices.contains(idx) else { return nil }
        return visibleItems[idx]
    }

    var hasSession: Bool {
        !rootPath.isEmpty || !allItems.isEmpty
    }

    var windowTitle: String {
        if !hasSession { return "Folio" }
        if let item = selectedItem, isFullscreen {
            if let idx = selectedIndex {
                return "\(item.name) — \(idx + 1) of \(visibleItems.count)"
            }
            return item.name
        }
        if visibleItems.count == allItems.count {
            return "\(title) — \(allItems.count) \(allItems.count == 1 ? "item" : "items")"
        }
        return "\(title) — \(visibleItems.count) of \(allItems.count)"
    }

    func restoreLastSessionIfAvailable() {
        let state = engine.getRestoreState()
        self.recentFolders = state.recentFolders
        if let lastFolder = state.lastFolder {
            open(paths: [lastFolder])
        }
    }

    func savedWindowFrame() -> NSRect? {
        guard let frame = engine.getRestoreState().windowFrame else { return nil }
        guard frame.width >= 480, frame.height >= 360 else { return nil }
        return NSRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
    }

    func saveWindowFrame(_ rect: NSRect) {
        engine.setWindowFrame(frame: WindowFrame(
            x: Double(rect.origin.x),
            y: Double(rect.origin.y),
            width: Double(rect.size.width),
            height: Double(rect.size.height)
        ))
    }

    func open(paths: [String]) {
        guard !paths.isEmpty else { return }
        errorMessage = nil

        let eng = self.engine
        Task.detached(priority: .userInitiated) {
            do {
                let session = try eng.openPaths(paths: paths)
                await MainActor.run {
                    self.applySession(session)
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func applySession(_ session: FolderSession) {
        self.rootPath = session.rootPath
        self.title = session.title
        self.allItems = session.items
        self.sortField = session.sortField
        self.sortDirection = session.sortDirection
        self.searchQuery = ""
        self.searchActive = false
        self.visibleItems = session.items
        self.selectedPath = session.selectedPath
        self.transportMode = false
        self.recentFolders = engine.getRecentFolders()

        if session.openedSingleFile && session.selectedPath != nil {
            self.isFullscreen = true
        } else if session.items.isEmpty {
            self.isFullscreen = false
        }

        prefetchNeighbors()
        refreshInspectorIfNeeded()
    }

    func setSort(field: SortField) {
        if sortField == field {
            sortDirection = (sortDirection == .ascending) ? .descending : .ascending
        } else {
            sortField = field
            sortDirection = (field == .dateModified || field == .size) ? .descending : .ascending
        }
        applySortAndFilter()
        engine.setFolderSort(folderPath: rootPath, field: sortField, direction: sortDirection)
    }

    func setSortDirection(_ direction: SortDirection) {
        guard sortDirection != direction else { return }
        sortDirection = direction
        applySortAndFilter()
        engine.setFolderSort(folderPath: rootPath, field: sortField, direction: sortDirection)
    }

    func updateSearchQuery(_ query: String) {
        searchQuery = query
        applySortAndFilter()
    }

    var statusSummary: String {
        let total = visibleItems.count
        if total == 0 {
            return allItems.isEmpty ? "0 items" : "0 of \(allItems.count) items"
        }
        if let idx = selectedIndex {
            if visibleItems.count == allItems.count {
                return "\(idx + 1) of \(total) selected"
            }
            return "\(idx + 1) of \(total) matching (\(allItems.count) total)"
        }
        return "\(total) \(total == 1 ? "item" : "items")"
    }

    func cachedDuration(for path: String) -> String? {
        durationCache[path]
    }

    func loadDuration(for item: MediaItem) async -> String? {
        guard item.kind == .video || item.kind == .audio else { return nil }
        if let cached = durationCache[item.path] {
            return cached
        }
        let asset = AVURLAsset(url: URL(fileURLWithPath: item.path))
        guard let cmDur = try? await asset.load(.duration) else { return nil }
        let secs = CMTimeGetSeconds(cmDur)
        guard secs.isFinite && secs > 0 else { return nil }
        let total = Int(secs.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        let formatted = h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
        durationCache[item.path] = formatted
        return formatted
    }

    func beginSearch(initialCharacter: String? = nil) {
        searchActive = true
        if let initialCharacter {
            searchQuery = initialCharacter
            applySortAndFilter()
        }
        focusSearchSubject.send()
    }

    func endSearch(clearQuery: Bool) {
        searchActive = false
        if clearQuery && !searchQuery.isEmpty {
            searchQuery = ""
            applySortAndFilter()
        }
    }

    private func applySortAndFilter() {
        allItems = engine.sortItems(items: allItems, field: sortField, direction: sortDirection)
        if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            visibleItems = allItems
        } else {
            visibleItems = engine.filterItems(items: allItems, query: searchQuery)
        }

        if let current = selectedPath, !visibleItems.contains(where: { $0.path == current }) {
            selectedPath = visibleItems.first?.path
        } else if selectedPath == nil {
            selectedPath = visibleItems.first?.path
        }

        prefetchNeighbors()
        refreshInspectorIfNeeded()
    }

    func select(path: String) {
        guard selectedPath != path else { return }
        selectedPath = path
        if let item = selectedItem, item.kind == .image {
            transportMode = false
        }
        scheduleSelectionSave(path: path)
        prefetchNeighbors()
        refreshInspectorIfNeeded()
    }

    func select(index: Int) {
        guard visibleItems.indices.contains(index) else { return }
        select(path: visibleItems[index].path)
    }

    func stepPrevious() {
        guard !visibleItems.isEmpty else { return }
        guard let idx = selectedIndex else {
            select(index: 0)
            return
        }
        if idx > 0 {
            select(index: idx - 1)
        }
    }

    func stepNext() {
        guard !visibleItems.isEmpty else { return }
        guard let idx = selectedIndex else {
            select(index: 0)
            return
        }
        if idx + 1 < visibleItems.count {
            select(index: idx + 1)
        }
    }

    func moveUp() {
        guard !visibleItems.isEmpty else { return }
        guard let idx = selectedIndex else {
            select(index: 0)
            return
        }
        let step = (browseMode == .grid) ? max(1, gridColumnCount) : 1
        let target = idx - step
        if target >= 0 {
            select(index: target)
        }
    }

    func moveDown() {
        guard !visibleItems.isEmpty else { return }
        guard let idx = selectedIndex else {
            select(index: 0)
            return
        }
        let step = (browseMode == .grid) ? max(1, gridColumnCount) : 1
        let target = idx + step
        if target < visibleItems.count {
            select(index: target)
        } else if browseMode == .grid && idx < visibleItems.count - 1 {
            // If we're on the second-to-last row and a partial last row exists, land on the last item
            let currentRow = idx / step
            let lastRow = (visibleItems.count - 1) / step
            if currentRow < lastRow {
                select(index: visibleItems.count - 1)
            }
        }
    }

    func jumpFirst() {
        guard !visibleItems.isEmpty else { return }
        select(index: 0)
    }

    func jumpLast() {
        guard !visibleItems.isEmpty else { return }
        select(index: visibleItems.count - 1)
    }

    func enterFullscreen() {
        guard selectedItem != nil else { return }
        transportMode = false
        isFullscreen = true
        prefetchNeighbors()
    }

    func exitFullscreen() {
        transportMode = false
        isFullscreen = false
    }

    func toggleInspector() {
        showInspector.toggle()
        refreshInspectorIfNeeded()
    }

    func clearRecentFolders() {
        engine.clearRecentFolders()
        recentFolders = []
    }

    func revealSelectedInFinder() {
        if let item = selectedItem {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
        } else if !rootPath.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: rootPath)])
        }
    }

    func copySelectedFile() {
        guard let item = selectedItem else { return }
        let url = URL(fileURLWithPath: item.path) as NSURL
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([url])
    }

    private func scheduleSelectionSave(path: String) {
        let folder = rootPath
        guard !folder.isEmpty else { return }
        selectionSaveTask?.cancel()
        selectionSaveTask = Task { [engine] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            engine.setFolderSelection(folderPath: folder, selectedPath: path)
        }
    }

    private func prefetchNeighbors() {
        guard let idx = selectedIndex else { return }
        var imagePaths: [String] = []
        for offset in [-1, 1] {
            let neighbor = idx + offset
            if visibleItems.indices.contains(neighbor), visibleItems[neighbor].kind == .image {
                imagePaths.append(visibleItems[neighbor].path)
            }
        }
        if !imagePaths.isEmpty {
            mediaDecoder.prefetchImages(paths: imagePaths)
        }
    }

    private func refreshInspectorIfNeeded() {
        metadataTask?.cancel()
        guard showInspector, let item = selectedItem else {
            if !showInspector {
                selectedMetadata = nil
            }
            return
        }
        metadataTask = Task {
            let enriched = await mediaDecoder.loadEnrichedMetadata(for: item)
            guard !Task.isCancelled else { return }
            self.selectedMetadata = enriched
        }
    }
}
