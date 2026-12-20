import AppKit
import AVFoundation
import Combine
import Foundation

enum BrowseMode: String, Equatable {
    case grid
    case list
    case gallery
}

enum MediaFilter: String, CaseIterable, Equatable {
    case all = "All"
    case image = "Photos"
    case video = "Videos"
    case audio = "Audio"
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

    @Published var mediaFilter: MediaFilter = .all
    @Published var gridThumbnailWidth: Double = 240
    @Published var searchActive: Bool = false
    @Published var searchQuery: String = ""
    @Published var transportMode: Bool = false
    @Published var isSlideshowRunning: Bool = false
    @Published var imageRotationDegrees: [String: Int] = [:]

    let focusSearchSubject = PassthroughSubject<Void, Never>()
    let playbackSubject = PassthroughSubject<PlaybackAction, Never>()

    @Published private(set) var recentFolders: [String] = []
    @Published private(set) var selectedMetadata: EnrichedMetadata? = nil
    @Published private(set) var errorMessage: String? = nil

    var gridColumnCount: Int = 4

    private var durationCache: [String: String] = [:]
    private var metadataTask: Task<Void, Never>?
    private var selectionSaveTask: Task<Void, Never>?
    private var slideshowTask: Task<Void, Never>?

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

    var canGoUp: Bool {
        !rootPath.isEmpty && rootPath != "/"
    }

    func goUp() {
        guard canGoUp else { return }
        let currentFolder = rootPath
        let parent = URL(fileURLWithPath: currentFolder).deletingLastPathComponent().path
        open(paths: [parent], preferredSelection: currentFolder)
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

    func count(for filter: MediaFilter) -> Int {
        switch filter {
        case .all: return allItems.count
        case .image: return allItems.filter { $0.kind == .image }.count
        case .video: return allItems.filter { $0.kind == .video }.count
        case .audio: return allItems.filter { $0.kind == .audio }.count
        }
    }

    func rotation(for path: String) -> Int {
        imageRotationDegrees[path] ?? 0
    }

    func rotateSelected(by deltaDegrees: Int) {
        guard let item = selectedItem, item.kind == .image else { return }
        let current = imageRotationDegrees[item.path] ?? 0
        imageRotationDegrees[item.path] = (current + deltaDegrees + 360) % 360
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

    func open(paths: [String], preferredSelection: String? = nil) {
        guard !paths.isEmpty else { return }
        stopSlideshow()
        errorMessage = nil

        let eng = self.engine
        Task.detached(priority: .userInitiated) {
            do {
                let session = try eng.openPaths(paths: paths)
                await MainActor.run {
                    self.applySession(session, preferredSelection: preferredSelection)
                }
            } catch {
                await MainActor.run {
                    self.errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func applySession(_ session: FolderSession, preferredSelection: String? = nil) {
        self.rootPath = session.rootPath
        self.title = session.title
        self.allItems = session.items
        self.sortField = session.sortField
        self.sortDirection = session.sortDirection
        self.mediaFilter = .all
        self.searchQuery = ""
        self.searchActive = false
        self.visibleItems = session.items
        if let preferredSelection, session.items.contains(where: { $0.path == preferredSelection }) {
            self.selectedPath = preferredSelection
        } else {
            self.selectedPath = session.selectedPath
        }
        self.transportMode = false
        self.recentFolders = engine.getRecentFolders()

        if session.openedSingleFile && session.selectedPath != nil {
            self.isFullscreen = true
        } else {
            self.isFullscreen = false
        }

        prefetchNeighbors()
        refreshInspectorIfNeeded()
    }

    func setMediaFilter(_ filter: MediaFilter) {
        guard mediaFilter != filter else { return }
        mediaFilter = filter
        applySortAndFilter()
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

        let kindFiltered: [MediaItem]
        switch mediaFilter {
        case .all: kindFiltered = allItems
        case .image: kindFiltered = allItems.filter { $0.kind == .image }
        case .video: kindFiltered = allItems.filter { $0.kind == .video }
        case .audio: kindFiltered = allItems.filter { $0.kind == .audio }
        }

        if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            visibleItems = kindFiltered
        } else {
            visibleItems = engine.filterItems(items: kindFiltered, query: searchQuery)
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
        guard var idx = selectedIndex else {
            select(index: 0)
            return
        }
        while idx > 0 {
            idx -= 1
            if !isFullscreen || visibleItems[idx].kind != .folder {
                select(index: idx)
                return
            }
        }
    }

    func stepNext() {
        guard !visibleItems.isEmpty else { return }
        guard var idx = selectedIndex else {
            select(index: 0)
            return
        }
        while idx + 1 < visibleItems.count {
            idx += 1
            if !isFullscreen || visibleItems[idx].kind != .folder {
                select(index: idx)
                return
            }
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

    func enterFullscreen(path: String? = nil) {
        if let path {
            select(path: path)
        }
        guard let item = selectedItem else { return }
        if item.kind == .folder {
            open(paths: [item.path])
            return
        }
        transportMode = false
        isFullscreen = true
        prefetchNeighbors()
    }

    func exitFullscreen() {
        stopSlideshow()
        transportMode = false
        isFullscreen = false
    }

    func switchBrowseMode(_ mode: BrowseMode) {
        stopSlideshow()
        transportMode = false
        isFullscreen = false
        browseMode = mode
    }

    func toggleInspector() {
        showInspector.toggle()
        refreshInspectorIfNeeded()
    }

    func inspectItem(path: String) {
        select(path: path)
        showInspector = true
        refreshInspectorIfNeeded()
    }

    // MARK: - Slideshow

    func toggleSlideshow() {
        if isSlideshowRunning {
            stopSlideshow()
        } else {
            startSlideshow()
        }
    }

    func startSlideshow() {
        let mediaItems = visibleItems.filter { $0.kind != .folder }
        guard !mediaItems.isEmpty else { return }
        if selectedItem?.kind == .folder || selectedItem == nil {
            select(path: mediaItems[0].path)
        }
        if !isFullscreen {
            enterFullscreen()
        }
        isSlideshowRunning = true
        slideshowTask?.cancel()
        slideshowTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard !Task.isCancelled else { break }
                await MainActor.run {
                    guard let self, self.isSlideshowRunning else { return }
                    let currentMedia = self.visibleItems.filter { $0.kind != .folder }
                    guard !currentMedia.isEmpty else { self.stopSlideshow(); return }
                    if let sel = self.selectedPath,
                       let pos = currentMedia.firstIndex(where: { $0.path == sel }) {
                        let next = (pos + 1) % currentMedia.count
                        self.select(path: currentMedia[next].path)
                    } else {
                        self.select(path: currentMedia[0].path)
                    }
                }
            }
        }
    }

    func stopSlideshow() {
        isSlideshowRunning = false
        slideshowTask?.cancel()
        slideshowTask = nil
    }

    // MARK: - File Actions

    func clearRecentFolders() {
        engine.clearRecentFolders()
        recentFolders = []
    }

    func revealInFinder(path: String? = nil) {
        let target = path ?? selectedItem?.path ?? (rootPath.isEmpty ? nil : rootPath)
        guard let target else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: target)])
    }

    func revealSelectedInFinder() {
        revealInFinder(path: nil)
    }

    func copyFile(path: String? = nil) {
        guard let target = path ?? selectedItem?.path else { return }
        let url = URL(fileURLWithPath: target) as NSURL
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([url])
    }

    func copySelectedFile() {
        copyFile(path: nil)
    }

    func copyPath(path: String? = nil) {
        guard let target = path ?? selectedItem?.path else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(target, forType: .string)
    }

    func openWithDefaultApp(path: String? = nil) {
        guard let target = path ?? selectedItem?.path else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: target))
    }

    func setAsDesktopWallpaper(path: String? = nil) {
        guard let target = path ?? selectedItem?.path else { return }
        let url = URL(fileURLWithPath: target)
        guard let screen = NSScreen.main else { return }
        do {
            try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [:])
        } catch {
            errorMessage = "Could not set wallpaper: \(error.localizedDescription)"
        }
    }

    func duplicateItem(path: String? = nil) {
        guard let target = path ?? selectedItem?.path else { return }
        let src = URL(fileURLWithPath: target)
        let dir = src.deletingLastPathComponent()
        let base = src.deletingPathExtension().lastPathComponent
        let ext = src.pathExtension

        var candidate = dir.appendingPathComponent("\(base) copy").appendingPathExtension(ext)
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = dir.appendingPathComponent("\(base) copy \(counter)").appendingPathExtension(ext)
            counter += 1
        }

        do {
            try FileManager.default.copyItem(at: src, to: candidate)
            if !rootPath.isEmpty {
                open(paths: [rootPath])
            }
        } catch {
            errorMessage = "Could not duplicate file: \(error.localizedDescription)"
        }
    }

    func trashItem(path: String? = nil) {
        guard let target = path ?? selectedItem?.path else { return }
        let url = URL(fileURLWithPath: target)
        let currentIdx = visibleItems.firstIndex(where: { $0.path == target })

        do {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            allItems.removeAll(where: { $0.path == target })
            visibleItems.removeAll(where: { $0.path == target })

            if selectedPath == target {
                if let idx = currentIdx {
                    if visibleItems.indices.contains(idx) {
                        selectedPath = visibleItems[idx].path
                    } else if idx > 0 && visibleItems.indices.contains(idx - 1) {
                        selectedPath = visibleItems[idx - 1].path
                    } else {
                        selectedPath = visibleItems.first?.path
                    }
                } else {
                    selectedPath = visibleItems.first?.path
                }
            }

            if visibleItems.isEmpty {
                isFullscreen = false
            }
            refreshInspectorIfNeeded()
        } catch {
            errorMessage = "Could not move to Trash: \(error.localizedDescription)"
        }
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
