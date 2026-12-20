import AppKit
import SwiftUI

struct MediaGalleryView: View {
    @ObservedObject var store: FolioStore

    var body: some View {
        VStack(spacing: 0) {
            FullscreenMediaView(store: store, showEdgeNavigation: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider()

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 8) {
                        ForEach(store.visibleItems, id: \.path) { item in
                            FilmstripTile(
                                item: item,
                                isSelected: store.selectedPath == item.path,
                                loader: store.thumbnailLoader
                            )
                            .id(item.path)
                            .onTapGesture(count: 2) {
                                store.enterFullscreen(path: item.path)
                            }
                            .onTapGesture(count: 1) {
                                store.select(path: item.path)
                            }
                            .contextMenu {
                                MediaItemContextMenu(item: item, store: store)
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
                .frame(height: 82)
                .background(Color(nsColor: .controlBackgroundColor))
                .onChange(of: store.selectedPath) { newPath in
                    if let newPath {
                        withAnimation(.easeOut(duration: 0.15)) {
                            proxy.scrollTo(newPath, anchor: .center)
                        }
                    }
                }
                .onAppear {
                    if let path = store.selectedPath {
                        proxy.scrollTo(path, anchor: .center)
                    }
                }
            }
        }
    }
}

private struct FilmstripTile: View {
    let item: MediaItem
    let isSelected: Bool
    let loader: ThumbnailLoader

    @State private var thumb: NSImage?

    var body: some View {
        ZStack {
            Color(nsColor: .quaternaryLabelColor).opacity(0.18)

            if item.kind == .folder {
                Image(systemName: "folder.fill")
                    .font(.system(size: 24))
                    .foregroundColor(.blue)
            } else if let thumb {
                Image(nsImage: thumb)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else if item.kind == .audio {
                Image(systemName: "music.note")
                    .font(.system(size: 16))
                    .foregroundColor(.secondary)
            }
        }
        .frame(width: 84, height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .stroke(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
        )
        .task(id: item.path) {
            if let hit = loader.cachedInMemory(for: item, maxPixelSize: 180) {
                thumb = hit
            } else {
                thumb = await loader.loadThumbnail(for: item, maxPixelSize: 180)
            }
        }
    }
}
