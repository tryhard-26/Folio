import SwiftUI

struct EmptyStateView: View {
    @ObservedObject var store: FolioStore
    let onOpenFolder: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Spacer()

            VStack(spacing: 12) {
                Text("Open a folder or drop media files here.")
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)

                Button("Open Folder", action: onOpenFolder)
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
            }

            if !store.recentFolders.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Recent Folders")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(.bottom, 2)

                    ForEach(store.recentFolders.prefix(6), id: \.self) { folderPath in
                        Button {
                            store.open(paths: [folderPath])
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "folder")
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                                Text(URL(fileURLWithPath: folderPath).lastPathComponent)
                                    .font(.system(size: 13))
                                    .foregroundColor(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 12)
                                Text(abbreviatedPath(folderPath))
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .contentShape(Rectangle())
                            .padding(.vertical, 4)
                            .padding(.horizontal, 6)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: 400)
                .padding(.top, 16)
            }

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func abbreviatedPath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }
}
