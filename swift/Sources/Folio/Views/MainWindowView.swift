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
                HStack {
                    Spacer()
                    Text(store.statusSummary)
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundColor(.secondary)
                    Spacer()
                }
                .frame(height: 24)
                .background(Color(nsColor: .windowBackgroundColor))
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .top) {
            if let error = store.errorMessage {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color.red.opacity(0.85))
                    .cornerRadius(4)
                    .padding(.top, 46)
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

    @ViewBuilder
    private var contentArea: some View {
        if !store.hasSession {
            EmptyStateView(store: store, onOpenFolder: onOpenFolder)
        } else if store.isFullscreen {
            FullscreenMediaView(store: store)
        } else if store.visibleItems.isEmpty {
            VStack(spacing: 8) {
                Text(store.searchQuery.isEmpty ? "No supported media in this folder." : "No matching items.")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                if !store.searchQuery.isEmpty {
                    Button("Clear Filter") {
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
            // Space for macOS traffic lights
            Spacer().frame(width: 68)

            // Left: Back (in fullscreen) + Folder picker menu
            if store.isFullscreen {
                Button {
                    store.exitFullscreen()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 12, weight: .semibold))
                        Text(store.title)
                            .font(.system(size: 13, weight: .medium))
                            .lineLimit(1)
                    }
                    .foregroundColor(.primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                }
                .buttonStyle(.plain)
                .help("Back to Browser (Esc)")

                if let item = store.selectedItem {
                    Text(item.name)
                        .font(.system(size: 12.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            } else {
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
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .font(.system(size: 13, weight: .regular))
                            .foregroundColor(.secondary)
                        Text(store.hasSession ? store.title : "Folio")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                    }
                    .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            Spacer(minLength: 12)

            if store.hasSession {
                // View mode segmented control (Grid | List | Gallery)
                HStack(spacing: 0) {
                    viewSegment(mode: .grid, symbol: "square.grid.2x2", help: "Grid View (⌘1)")
                    viewSegment(mode: .list, symbol: "list.bullet", help: "List View (⌘2)")
                    viewSegment(mode: .gallery, symbol: "squares.below.rectangle", help: "Gallery View (⌘3)")
                }
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.18))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color(nsColor: .separatorColor), lineWidth: 0.5)
                )

                // Fullscreen toggle button
                Button {
                    if store.isFullscreen {
                        store.exitFullscreen()
                    } else {
                        store.enterFullscreen()
                    }
                } label: {
                    Image(systemName: store.isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(store.isFullscreen ? .accentColor : .primary)
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(store.selectedItem == nil)
                .help(store.isFullscreen ? "Exit Fullscreen (Esc)" : "Fullscreen Item (Return)")

                // Sort menu button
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
                            if store.sortDirection == .ascending {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                    Button {
                        store.setSortDirection(.descending)
                    } label: {
                        HStack {
                            Text("Descending")
                            if store.sortDirection == .descending {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 2) {
                        Image(systemName: "line.3.horizontal.decrease")
                            .font(.system(size: 12.5, weight: .regular))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .foregroundColor(.primary)
                    .frame(height: 24)
                    .padding(.horizontal, 5)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Sort")

                // Info Inspector toggle
                Button {
                    store.toggleInspector()
                } label: {
                    Image(systemName: store.showInspector ? "info.circle.fill" : "info.circle")
                        .font(.system(size: 13.5))
                        .foregroundColor(store.showInspector ? .accentColor : .primary)
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show Info (⌘I)")

                // Inline Search field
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
                .frame(width: 170, height: 24)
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
        .padding(.trailing, 12)
        .frame(height: 38)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func viewSegment(mode: BrowseMode, symbol: String, help: String) -> some View {
        let active = !store.isFullscreen && store.browseMode == mode
        return Button {
            store.isFullscreen = false
            store.browseMode = mode
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundColor(active ? .primary : .secondary)
                .frame(width: 30, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(active ? Color(nsColor: .selectedControlColor).opacity(0.45) : Color.clear)
                        .padding(1)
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
