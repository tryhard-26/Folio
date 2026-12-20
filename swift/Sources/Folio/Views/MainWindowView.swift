import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MainWindowView: View {
    @ObservedObject var store: FolioStore
    let onOpenFolder: () -> Void
    let onOpenFile: () -> Void

    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            WindowHeaderBar(
                store: store,
                onOpenFolder: onOpenFolder,
                onOpenFile: onOpenFile
            )
            .zIndex(10)

            Divider()

            HStack(spacing: 0) {
                contentArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if store.showInspector && store.hasSession {
                    Divider()
                    InspectorView(store: store)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if store.hasSession && !store.isFullscreen {
                Divider()
                statusBar
            }
        }
        .overlay(alignment: .top) {
            if let error = store.errorMessage {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.red.opacity(0.85))
                    .cornerRadius(4)
                    .padding(.top, 48)
            }
        }
        .overlay {
            if isDropTargeted {
                Rectangle()
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
    }

    private var statusBar: some View {
        HStack(spacing: 12) {
            if let item = store.selectedItem {
                Text(item.kind == .folder
                     ? "\(item.name) · Folder"
                     : "\(item.name) · \(ByteCountFormatter.string(fromByteCount: Int64(item.sizeBytes), countStyle: .file))")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 280, alignment: .leading)
            } else {
                Spacer().frame(maxWidth: 280)
            }

            Spacer()

            Text(store.statusSummary)
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundColor(.secondary)

            Spacer()

            if store.browseMode == .grid {
                HStack(spacing: 6) {
                    Image(systemName: "square.grid.3x3")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    Slider(value: $store.gridThumbnailWidth, in: 130...420)
                        .controlSize(.mini)
                        .frame(width: 96)
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: 280, alignment: .trailing)
            } else {
                Spacer().frame(maxWidth: 280)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var contentArea: some View {
        if !store.hasSession {
            EmptyStateView(store: store, onOpenFolder: onOpenFolder)
        } else if store.isFullscreen {
            FullscreenMediaView(store: store)
        } else if store.visibleItems.isEmpty {
            VStack(spacing: 8) {
                Text(store.searchQuery.isEmpty && store.mediaFilter == .all
                     ? "No supported media in this folder."
                     : "No matching items.")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                if !store.searchQuery.isEmpty || store.mediaFilter != .all {
                    Button("Show All") {
                        store.setMediaFilter(.all)
                        store.endSearch(clearQuery: true)
                    }
                    .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        } else {
            switch store.browseMode {
            case .grid:
                MediaGridView(store: store)
            case .list:
                MediaListView(store: store)
            case .gallery:
                MediaGalleryView(store: store)
            }
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        let group = DispatchGroup()
        var urls: [URL] = []
        let lock = NSLock()

        for provider in providers {
            guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { continue }
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                } else if let url = item as? URL {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                }
            }
        }

        group.notify(queue: .main) {
            let paths = urls.map(\.path)
            if !paths.isEmpty {
                store.open(paths: paths)
            }
        }
        return !providers.isEmpty
    }
}

private struct WindowHeaderBar: View {
    @ObservedObject var store: FolioStore
    let onOpenFolder: () -> Void
    let onOpenFile: () -> Void

    @FocusState private var searchFocused: Bool

    var body: some View {
        HStack(spacing: 10) {
            // Left: Back (in fullscreen) or Parent Folder Up button + Folder menu
            if store.isFullscreen {
                Button {
                    store.exitFullscreen()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Back")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 26)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Back to Browser (Esc)")
            } else if store.canGoUp {
                Button {
                    store.goUp()
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.primary)
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Enclosing Folder (⌘↑)")
            }

            Menu {
                Button("Open Folder…", action: onOpenFolder)
                Button("Open File…", action: onOpenFile)
                if !store.recentFolders.isEmpty {
                    Divider()
                    ForEach(store.recentFolders, id: \.self) { folder in
                        Button(URL(fileURLWithPath: folder).lastPathComponent) {
                            store.open(paths: [folder])
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "folder")
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                    Text(store.hasSession ? store.title : "Open Folder")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 6)
                .frame(height: 26)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            if store.hasSession {
                Divider().frame(height: 16)

                // Media Type Filter Bar
                HStack(spacing: 2) {
                    ForEach(MediaFilter.allCases, id: \.self) { filter in
                        let active = store.mediaFilter == filter
                        let count = store.count(for: filter)
                        Button {
                            store.setMediaFilter(filter)
                        } label: {
                            Text(filter == .all ? "All" : "\(filter.rawValue) (\(count))")
                                .font(.system(size: 11.5, weight: active ? .medium : .regular))
                                .foregroundColor(active ? .primary : .secondary)
                                .padding(.horizontal, 8)
                                .frame(height: 24)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(active ? Color(nsColor: .selectedControlColor).opacity(0.45) : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.15))
                )
            }

            Spacer(minLength: 8)

            if store.hasSession {
                // View Mode Switcher: Grid | List | Gallery | Fullscreen
                HStack(spacing: 1) {
                    modeButton(
                        active: !store.isFullscreen && store.browseMode == .grid,
                        symbol: "square.grid.2x2",
                        help: "Grid View (⌘1)"
                    ) {
                        store.switchBrowseMode(.grid)
                    }

                    modeButton(
                        active: !store.isFullscreen && store.browseMode == .list,
                        symbol: "list.bullet",
                        help: "List View (⌘2)"
                    ) {
                        store.switchBrowseMode(.list)
                    }

                    modeButton(
                        active: !store.isFullscreen && store.browseMode == .gallery,
                        symbol: "squares.below.rectangle",
                        help: "Gallery View (⌘3)"
                    ) {
                        store.switchBrowseMode(.gallery)
                    }

                    modeButton(
                        active: store.isFullscreen,
                        symbol: "arrow.up.left.and.arrow.down.right",
                        help: "Fullscreen View (⌘4)"
                    ) {
                        if store.isFullscreen {
                            store.exitFullscreen()
                        } else {
                            store.enterFullscreen()
                        }
                    }
                    .disabled(store.selectedItem == nil)
                }
                .padding(2)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.18))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color(nsColor: .separatorColor), lineWidth: 0.5)
                )

                // Slideshow button
                Button {
                    store.toggleSlideshow()
                } label: {
                    Image(systemName: store.isSlideshowRunning ? "pause.rectangle.fill" : "play.rectangle")
                        .font(.system(size: 13.5))
                        .foregroundColor(store.isSlideshowRunning ? .accentColor : .primary)
                        .frame(width: 28, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(store.isSlideshowRunning ? "Stop Slideshow" : "Start Slideshow (⇧⌘S)")

                // Sort menu
                Menu {
                    sortOption("Name", field: .name)
                    sortOption("Date Modified", field: .dateModified)
                    sortOption("Size", field: .size)
                    sortOption("Kind", field: .kind)
                    Divider()
                    Button {
                        store.setSortDirection(.ascending)
                    } label: {
                        HStack {
                            Text("Ascending")
                            if store.sortDirection == .ascending { Image(systemName: "checkmark") }
                        }
                    }
                    Button {
                        store.setSortDirection(.descending)
                    } label: {
                        HStack {
                            Text("Descending")
                            if store.sortDirection == .descending { Image(systemName: "checkmark") }
                        }
                    }
                } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.system(size: 12.5))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .foregroundColor(.primary)
                    .frame(height: 26)
                    .padding(.horizontal, 5)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Sort")

                // Info / Properties toggle
                Button {
                    store.toggleInspector()
                } label: {
                    Image(systemName: store.showInspector ? "info.circle.fill" : "info.circle")
                        .font(.system(size: 14))
                        .foregroundColor(store.showInspector ? .accentColor : .primary)
                        .frame(width: 28, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Properties & Metadata (⌘I)")

                // Search field
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)

                    TextField("Search", text: Binding(
                        get: { store.searchQuery },
                        set: { store.updateSearchQuery($0) }
                    ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .focused($searchFocused)
                    .onSubmit {
                        searchFocused = false
                        store.searchActive = false
                    }

                    if !store.searchQuery.isEmpty {
                        Button {
                            store.endSearch(clearQuery: true)
                            searchFocused = false
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundColor(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .frame(width: 165, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.18))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(searchFocused ? Color.accentColor : Color(nsColor: .separatorColor), lineWidth: searchFocused ? 1 : 0.5)
                )
                .onReceive(store.focusSearchSubject) {
                    searchFocused = true
                }
                .onChange(of: searchFocused) { focused in
                    store.searchActive = focused
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private func modeButton(active: Bool, symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundColor(active ? .primary : .secondary)
                .frame(width: 30, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(active ? Color(nsColor: .selectedControlColor).opacity(0.55) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func sortOption(_ label: String, field: SortField) -> some View {
        Button {
            store.setSort(field: field)
        } label: {
            HStack {
                Text(label)
                if store.sortField == field {
                    Image(systemName: "checkmark")
                }
            }
        }
    }
}
