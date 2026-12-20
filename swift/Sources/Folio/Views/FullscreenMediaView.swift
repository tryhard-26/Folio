import AppKit
import AVFoundation
import Combine
import SwiftUI

struct FullscreenMediaView: View {
    @ObservedObject var store: FolioStore
    var showEdgeNavigation: Bool = true

    @State private var chromeVisible: Bool = true
    @State private var chromeHideTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)

            if let item = store.selectedItem {
                switch item.kind {
                case .folder:
                    VStack(spacing: 14) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 64))
                            .foregroundColor(.blue)
                        Text(item.name)
                            .font(.system(size: 16, weight: .semibold))
                        Button("Open Folder") {
                            store.open(paths: [item.path])
                        }
                        .controlSize(.large)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contextMenu {
                        MediaItemContextMenu(item: item, store: store)
                    }
                case .image:
                    FullscreenImageStage(item: item, store: store, controlsVisible: chromeVisible)
                        .id(item.path)
                        .contextMenu {
                            MediaItemContextMenu(item: item, store: store)
                        }
                case .video, .audio:
                    FullscreenAVStage(item: item, store: store)
                        .id(item.path)
                        .contextMenu {
                            MediaItemContextMenu(item: item, store: store)
                        }
                }
            }

            if showEdgeNavigation && chromeVisible && store.visibleItems.count > 1 {
                HStack {
                    if let idx = store.selectedIndex, idx > 0 {
                        edgeNavButton(systemName: "chevron.left", label: "Previous") {
                            store.stepPrevious()
                        }
                    } else {
                        Spacer().frame(width: 36)
                    }

                    Spacer()

                    if let idx = store.selectedIndex, idx + 1 < store.visibleItems.count {
                        edgeNavButton(systemName: "chevron.right", label: "Next") {
                            store.stepNext()
                        }
                    } else {
                        Spacer().frame(width: 36)
                    }
                }
                .padding(.horizontal, 16)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MouseActivityDetector {
            revealChrome()
        })
        .onAppear {
            revealChrome()
        }
        .onDisappear {
            chromeHideTask?.cancel()
        }
    }

    private func edgeNavButton(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(.primary)
                .frame(width: 36, height: 36)
                .background(
                    Circle()
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.84))
                )
                .overlay(
                    Circle()
                        .stroke(Color(nsColor: .separatorColor), lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func revealChrome() {
        withAnimation(.easeOut(duration: 0.15)) {
            chromeVisible = true
        }
        chromeHideTask?.cancel()
        chromeHideTask = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeIn(duration: 0.25)) {
                    chromeVisible = false
                }
            }
        }
    }
}

private struct FullscreenImageStage: View {
    let item: MediaItem
    @ObservedObject var store: FolioStore
    let controlsVisible: Bool

    @State private var loaded: LoadedImage?
    @State private var placeholder: NSImage?
    @State private var zoomScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var dragStartOffset: CGSize = .zero
    @State private var magnifyBase: CGFloat = 1.0

    var body: some View {
        ZStack {
            GeometryReader { geo in
                ZStack {
                    if let image = loaded?.image ?? placeholder {
                        ZoomableImageSurface(
                            image: image,
                            isAnimated: loaded?.isAnimated ?? false,
                            zoomScale: zoomScale,
                            rotationDegrees: store.rotation(for: item.path),
                            offset: offset,
                            viewportSize: geo.size,
                            onDoubleClick: {
                                if !store.isFullscreen {
                                    store.enterFullscreen()
                                } else {
                                    resetZoom()
                                }
                            }
                        )
                        .frame(width: geo.size.width, height: geo.size.height)
                        .gesture(
                            MagnificationGesture()
                                .onChanged { value in
                                    zoomScale = min(max(magnifyBase * value, 1.0), 12.0)
                                    if zoomScale <= 1.01 { offset = .zero }
                                }
                                .onEnded { _ in
                                    magnifyBase = zoomScale
                                    if zoomScale <= 1.01 { resetZoom() }
                                }
                        )
                        .simultaneousGesture(
                            DragGesture()
                                .onChanged { value in
                                    guard zoomScale > 1.01 else { return }
                                    offset = CGSize(
                                        width: dragStartOffset.width + value.translation.width,
                                        height: dragStartOffset.height + value.translation.height
                                    )
                                }
                                .onEnded { _ in
                                    dragStartOffset = offset
                                }
                        )
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
            }

            if controlsVisible {
                VStack {
                    Spacer()
                    imageActionBar
                        .padding(.bottom, 16)
                }
                .transition(.opacity)
            }
        }
        .task(id: item.path) {
            resetZoom()
            if let cached = store.mediaDecoder.cachedFullImage(for: item.path) {
                loaded = cached
                placeholder = nil
                return
            }
            loaded = nil
            placeholder = store.thumbnailLoader.cachedInMemory(for: item, maxPixelSize: 320)
            let full = await store.mediaDecoder.loadFullImage(path: item.path)
            guard !Task.isCancelled else { return }
            loaded = full
            if full != nil { placeholder = nil }
        }
        .onReceive(store.playbackSubject) { action in
            switch action {
            case .zoomIn:
                zoomScale = min(zoomScale * 1.25, 12.0)
                magnifyBase = zoomScale
            case .zoomOut:
                zoomScale = max(zoomScale / 1.25, 1.0)
                magnifyBase = zoomScale
                if zoomScale <= 1.01 { resetZoom() }
            case .resetZoom:
                resetZoom()
            default:
                break
            }
        }
    }

    private var imageActionBar: some View {
        HStack(spacing: 10) {
            actionIcon("minus.magnifyingglass", help: "Zoom Out (-)") {
                store.playbackSubject.send(.zoomOut)
            }
            Button {
                resetZoom()
            } label: {
                Text(zoomScale <= 1.01 ? "Fit" : "\(Int((zoomScale * 100).rounded()))%")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundColor(.primary)
                    .frame(minWidth: 38)
            }
            .buttonStyle(.plain)
            .help("Reset Zoom (0)")

            actionIcon("plus.magnifyingglass", help: "Zoom In (+)") {
                store.playbackSubject.send(.zoomIn)
            }

            Divider().frame(height: 14)

            actionIcon("rotate.left", help: "Rotate Left") {
                store.rotateSelected(by: -90)
            }
            actionIcon("rotate.right", help: "Rotate Right") {
                store.rotateSelected(by: 90)
            }

            Divider().frame(height: 14)

            actionIcon(
                store.isSlideshowRunning ? "pause.fill" : "play.fill",
                tint: store.isSlideshowRunning ? .accentColor : .primary,
                help: store.isSlideshowRunning ? "Stop Slideshow" : "Start Slideshow"
            ) {
                store.toggleSlideshow()
            }

            actionIcon("info.circle", tint: store.showInspector ? .accentColor : .primary, help: "Properties & Metadata (⌘I)") {
                store.toggleInspector()
            }

            actionIcon("arrow.up.forward.app", help: "Open With Default App") {
                store.openWithDefaultApp(path: item.path)
            }

            actionIcon("trash", help: "Move to Trash (⌘⌫)") {
                store.trashItem(path: item.path)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 0.5)
        )
    }

    private func actionIcon(_ systemName: String, tint: Color = .primary, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13))
                .foregroundColor(tint)
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func resetZoom() {
        zoomScale = 1.0
        magnifyBase = 1.0
        offset = .zero
        dragStartOffset = .zero
    }
}

private struct ZoomableImageSurface: NSViewRepresentable {
    let image: NSImage
    let isAnimated: Bool
    let zoomScale: CGFloat
    let rotationDegrees: Int
    let offset: CGSize
    let viewportSize: CGSize
    let onDoubleClick: () -> Void

    func makeNSView(context: Context) -> DoubleClickImageView {
        let view = DoubleClickImageView()
        view.imageScaling = .scaleProportionallyUpOrDown
        view.imageAlignment = .alignCenter
        view.animates = isAnimated
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        view.clipsToBounds = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.onDoubleClick = onDoubleClick
        return view
    }

    func updateNSView(_ nsView: DoubleClickImageView, context: Context) {
        if nsView.image !== image {
            nsView.image = image
        }
        nsView.animates = isAnimated
        nsView.onDoubleClick = onDoubleClick
        nsView.wantsLayer = true

        let cx = viewportSize.width / 2
        let cy = viewportSize.height / 2
        let radians = -CGFloat(rotationDegrees) * .pi / 180.0
        var transform = CATransform3DIdentity
        transform = CATransform3DTranslate(transform, cx + offset.width, cy - offset.height, 0)
        transform = CATransform3DRotate(transform, radians, 0, 0, 1)
        transform = CATransform3DScale(transform, zoomScale, zoomScale, 1)
        transform = CATransform3DTranslate(transform, -cx, -cy, 0)
        nsView.layer?.sublayerTransform = transform
    }
}

private final class DoubleClickImageView: NSImageView {
    var onDoubleClick: (() -> Void)?

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onDoubleClick?()
        } else {
            super.mouseDown(with: event)
        }
    }
}

private struct FullscreenAVStage: View {
    let item: MediaItem
    @ObservedObject var store: FolioStore

    @StateObject private var controller = AVStageController()
    @State private var artwork: NSImage?
    @State private var audioTags: AudioSummary?
    @State private var controlsVisible: Bool = true
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            if item.kind == .video {
                VideoLayerRepresentable(player: controller.player)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        controller.togglePlayPause()
                        revealControlsTemporarily()
                    }
            } else {
                audioContent
            }

            if controlsVisible || item.kind == .audio {
                VStack {
                    Spacer()
                    transportBar
                        .padding(.horizontal, 20)
                        .padding(.bottom, 18)
                }
                .transition(.opacity)
            }
        }
        .background(MouseActivityDetector {
            revealControlsTemporarily()
        })
        .onAppear {
            controller.load(url: URL(fileURLWithPath: item.path), autoPlay: true)
            revealControlsTemporarily()
        }
        .onDisappear {
            hideTask?.cancel()
            controller.teardown()
        }
        .task(id: item.path) {
            guard item.kind == .audio else { return }
            async let art = store.mediaDecoder.loadAudioArtwork(path: item.path)
            async let meta = store.mediaDecoder.loadEnrichedMetadata(for: item)
            let (loadedArt, loadedMeta) = await (art, meta)
            guard !Task.isCancelled else { return }
            artwork = loadedArt
            audioTags = loadedMeta.base.audio
        }
        .onReceive(store.playbackSubject) { action in
            revealControlsTemporarily()
            switch action {
            case .togglePlayPause:
                controller.togglePlayPause()
            case .seekBy(let delta):
                controller.seek(by: delta)
            case .adjustVolume(let delta):
                controller.adjustVolume(by: delta)
            case .toggleMute:
                controller.toggleMute()
            default:
                break
            }
        }
    }

    private var audioContent: some View {
        VStack(spacing: 18) {
            Spacer()

            if let artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 280, maxHeight: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }

            VStack(spacing: 4) {
                Text(audioTags?.title ?? item.name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)

                if let subtitle = audioSubtitle {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: 440)

            Spacer()
            Spacer().frame(height: 64)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private var audioSubtitle: String? {
        let parts = [audioTags?.artist, audioTags?.album].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " — ")
    }

    private var transportBar: some View {
        HStack(spacing: 12) {
            Button {
                controller.togglePlayPause()
                revealControlsTemporarily()
            } label: {
                Image(systemName: controller.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 13))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)

            Text(formatTime(controller.currentTime))
                .font(.system(size: 11).monospacedDigit())
                .foregroundColor(.secondary)
                .frame(minWidth: 42, alignment: .trailing)

            Slider(
                value: Binding(
                    get: { controller.duration > 0 ? controller.currentTime : 0 },
                    set: { newVal in
                        controller.seek(to: newVal)
                        revealControlsTemporarily()
                    }
                ),
                in: 0...max(controller.duration, 0.1)
            )
            .controlSize(.small)

            Text(formatTime(controller.duration))
                .font(.system(size: 11).monospacedDigit())
                .foregroundColor(.secondary)
                .frame(minWidth: 42, alignment: .leading)

            Button {
                controller.toggleMute()
                revealControlsTemporarily()
            } label: {
                Image(systemName: volumeIcon)
                    .font(.system(size: 12))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)

            Slider(
                value: Binding(
                    get: { Double(controller.isMuted ? 0 : controller.volume) },
                    set: { val in
                        controller.setVolume(Float(val))
                        revealControlsTemporarily()
                    }
                ),
                in: 0...1
            )
            .controlSize(.small)
            .frame(width: 72)

            if store.transportMode {
                Text("Seek")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.accentColor)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.92))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 0.5)
        )
        .frame(maxWidth: 680)
    }

    private var volumeIcon: String {
        if controller.isMuted || controller.volume <= 0.01 {
            return "speaker.slash.fill"
        } else if controller.volume < 0.5 {
            return "speaker.wave.1.fill"
        }
        return "speaker.wave.2.fill"
    }

    private func revealControlsTemporarily() {
        withAnimation(.easeOut(duration: 0.15)) {
            controlsVisible = true
        }
        hideTask?.cancel()
        guard item.kind == .video else { return }
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if controller.isPlaying && !store.transportMode {
                    withAnimation(.easeIn(duration: 0.25)) {
                        controlsVisible = false
                    }
                }
            }
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}

@MainActor
private final class AVStageController: ObservableObject {
    let player = AVPlayer()

    @Published var isPlaying: Bool = false
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0
    @Published var volume: Float = 1.0
    @Published var isMuted: Bool = false

    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var rateObserver: NSKeyValueObservation?

    func load(url: URL, autoPlay: Bool) {
        teardown()
        let item = AVPlayerItem(url: url)
        player.replaceCurrentItem(with: item)
        player.volume = volume
        player.isMuted = isMuted

        Task {
            if let cmDur = try? await item.asset.load(.duration) {
                let secs = CMTimeGetSeconds(cmDur)
                if secs.isFinite && secs > 0 {
                    self.duration = secs
                }
            }
        }

        let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self else { return }
            let secs = CMTimeGetSeconds(time)
            if secs.isFinite {
                Task { @MainActor in
                    self.currentTime = secs
                    if self.duration <= 0, let dur = self.player.currentItem?.duration {
                        let d = CMTimeGetSeconds(dur)
                        if d.isFinite && d > 0 { self.duration = d }
                    }
                }
            }
        }

        rateObserver = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            Task { @MainActor in
                self?.isPlaying = (player.timeControlStatus == .playing)
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isPlaying = false
            }
        }

        if autoPlay {
            player.play()
        }
    }

    func togglePlayPause() {
        if player.timeControlStatus == .playing {
            player.pause()
        } else {
            if duration > 0 && currentTime >= duration - 0.15 {
                player.seek(to: .zero)
            }
            player.play()
        }
    }

    func seek(to seconds: Double) {
        let clamped = min(max(0, seconds), max(duration, 0))
        let target = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = clamped
    }

    func seek(by delta: Double) {
        seek(to: currentTime + delta)
    }

    func setVolume(_ value: Float) {
        let clamped = min(max(0, value), 1)
        volume = clamped
        isMuted = clamped <= 0.001
        player.volume = clamped
        player.isMuted = isMuted
    }

    func adjustVolume(by delta: Float) {
        setVolume((isMuted ? 0 : volume) + delta)
    }

    func toggleMute() {
        isMuted.toggle()
        player.isMuted = isMuted
    }

    func teardown() {
        player.pause()
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        rateObserver?.invalidate()
        rateObserver = nil
        player.replaceCurrentItem(with: nil)
    }
}

private struct VideoLayerRepresentable: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ nsView: PlayerLayerView, context: Context) {
        if nsView.playerLayer.player !== player {
            nsView.playerLayer.player = player
        }
    }
}

private final class PlayerLayerView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        playerLayer.videoGravity = .resizeAspect
        layer?.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        playerLayer.frame = bounds
        CATransaction.commit()
    }
}

private struct MouseActivityDetector: NSViewRepresentable {
    let onMove: () -> Void

    func makeNSView(context: Context) -> TrackingNSView {
        let view = TrackingNSView()
        view.onMove = onMove
        return view
    }

    func updateNSView(_ nsView: TrackingNSView, context: Context) {
        nsView.onMove = onMove
    }

    final class TrackingNSView: NSView {
        var onMove: (() -> Void)?
        private var area: NSTrackingArea?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let area { removeTrackingArea(area) }
            let newArea = NSTrackingArea(
                rect: bounds,
                options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                owner: self,
                userInfo: nil
            )
            addTrackingArea(newArea)
            area = newArea
        }

        override func mouseMoved(with event: NSEvent) {
            onMove?()
        }
    }
}
