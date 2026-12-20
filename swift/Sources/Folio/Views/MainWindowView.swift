import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct MainWindowView: View {
    @ObservedObject var store: FolioStore
    let onOpenFolder: () -> Void

    @State private var isDropTargeted = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                if store.searchActive && store.hasSession && !store.isFullscreen {
                    SearchBarView(store: store)
                    Divider()
                }

                contentArea
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if store.showInspector && store.hasSession {
                Divider()
                InspectorView(store: store)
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
                    .padding(.top, 10)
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

private struct SearchBarView: View {
    @ObservedObject var store: FolioStore
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundColor(.secondary)

            TextField("Filter", text: Binding(
                get: { store.searchQuery },
                set: { store.updateSearchQuery($0) }
            ))
            .textFieldStyle(.plain)
            .font(.system(size: 13))
            .focused($isFocused)
            .onSubmit {
                store.endSearch(clearQuery: false)
            }

            if !store.searchQuery.isEmpty {
                Text("\(store.visibleItems.count)")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundColor(.secondary)

                Button {
                    store.endSearch(clearQuery: true)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color(nsColor: .controlBackgroundColor))
        .onAppear {
            isFocused = true
        }
    }
}
