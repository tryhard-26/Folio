import SwiftUI

struct InspectorView: View {
    @ObservedObject var store: FolioStore

    var body: some View {
        ScrollView {
            if let item = store.selectedItem {
                VStack(alignment: .leading, spacing: 16) {
                    Text(item.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        quickAction("Reveal", symbol: "folder") {
                            store.revealInFinder(path: item.path)
                        }
                        quickAction("Copy Path", symbol: "doc.on.doc") {
                            store.copyPath(path: item.path)
                        }
                        quickAction("Open", symbol: "arrow.up.forward.app") {
                            store.openWithDefaultApp(path: item.path)
                        }
                        quickAction("Trash", symbol: "trash") {
                            store.trashItem(path: item.path)
                        }
                    }

                    Divider()

                    section("File") {
                        row("Kind", kindLabel(item))
                        if let meta = store.selectedMetadata, let w = meta.width, let h = meta.height {
                            row("Dimensions", "\(w) × \(h)")
                            let mp = Double(w * h) / 1_000_000.0
                            if mp >= 0.1 {
                                row("Resolution", String(format: "%.1f MP", mp))
                            }
                            row("Aspect", aspectRatioLabel(w: w, h: h))
                        }
                        if let dur = store.selectedMetadata?.durationSeconds {
                            row("Duration", formatDuration(dur))
                        }
                        row("Size", formatBytes(item.sizeBytes))
                        row("Modified", formatDate(item.modifiedUnix))
                        if item.createdUnix != item.modifiedUnix {
                            row("Created", formatDate(item.createdUnix))
                        }
                        row("Location", URL(fileURLWithPath: item.path).deletingLastPathComponent().path)
                    }

                    if let exif = store.selectedMetadata?.base.exif {
                        Divider()
                        section("Camera") {
                            if let camera = combinedCamera(exif) {
                                row("Camera", camera)
                            }
                            if let lens = exif.lensModel {
                                row("Lens", lens)
                            }
                            if let focal = exif.focalLength {
                                row("Focal Length", focal)
                            }
                            if let aperture = exif.aperture {
                                row("Aperture", aperture)
                            }
                            if let shutter = exif.shutterSpeed {
                                row("Shutter", shutter)
                            }
                            if let iso = exif.iso {
                                row("ISO", iso)
                            }
                            if let taken = exif.dateTaken {
                                row("Taken", taken)
                            }
                        }
                    }

                    if let meta = store.selectedMetadata, hasMediaSection(meta) {
                        Divider()
                        section(item.kind == .audio ? "Audio" : "Media") {
                            if let title = meta.base.audio?.title {
                                row("Title", title)
                            }
                            if let artist = meta.base.audio?.artist {
                                row("Artist", artist)
                            }
                            if let album = meta.base.audio?.album {
                                row("Album", album)
                            }
                            if let vCodec = meta.videoCodec {
                                row("Video", vCodec)
                            }
                            if let aCodec = meta.audioCodec {
                                row("Audio", aCodec)
                            }
                            if let kbps = meta.bitrateKbps {
                                row("Bitrate", "\(kbps) kbps")
                            }
                            if let sr = meta.base.audio?.sampleRateHz {
                                row("Sample Rate", "\(sr) Hz")
                            }
                            if let ch = meta.base.audio?.channels {
                                row("Channels", ch == 1 ? "Mono" : (ch == 2 ? "Stereo" : "\(ch)"))
                            }
                        }
                    }
                }
                .padding(14)
            } else {
                Text("No item selected.")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
            }
        }
        .frame(width: 260)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder
    private func section<Content: View>(_ heading: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(heading)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondary)
            content()
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .frame(width: 82, alignment: .leading)
            Text(value)
                .font(.system(size: 12))
                .foregroundColor(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func hasMediaSection(_ meta: EnrichedMetadata) -> Bool {
        meta.videoCodec != nil
            || meta.audioCodec != nil
            || meta.bitrateKbps != nil
            || meta.base.audio?.title != nil
            || meta.base.audio?.artist != nil
            || meta.base.audio?.album != nil
            || meta.base.audio?.sampleRateHz != nil
    }

    private func combinedCamera(_ exif: ExifSummary) -> String? {
        switch (exif.cameraMake, exif.cameraModel) {
        case let (make?, model?):
            if model.lowercased().hasPrefix(make.lowercased()) {
                return model
            }
            return "\(make) \(model)"
        case let (_, model?):
            return model
        case let (make?, _):
            return make
        default:
            return nil
        }
    }

    private func kindLabel(_ item: MediaItem) -> String {
        let ext = item.extension.uppercased()
        switch item.kind {
        case .folder: return "Folder"
        case .image: return ext.isEmpty ? "Image" : "\(ext) Image"
        case .video: return ext.isEmpty ? "Video" : "\(ext) Video"
        case .audio: return ext.isEmpty ? "Audio" : "\(ext) Audio"
        }
    }

    private func quickAction(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12))
                .frame(maxWidth: .infinity, minHeight: 24)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .help(title)
    }

    private func aspectRatioLabel(w: Int, h: Int) -> String {
        guard w > 0 && h > 0 else { return "—" }
        func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
        let g = gcd(w, h)
        let rw = w / g
        let rh = h / g
        if rw <= 21 && rh <= 21 {
            return "\(rw):\(rh)"
        }
        return String(format: "%.2f:1", Double(w) / Double(h))
    }

    private func formatBytes(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private func formatDate(_ unix: Int64) -> String {
        guard unix > 0 else { return "—" }
        let date = Date(timeIntervalSince1970: TimeInterval(unix))
        return Self.dateFormatter.string(from: date)
    }

    private func formatDuration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()
}
