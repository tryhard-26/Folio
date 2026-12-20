import AppKit
import AVFoundation
import ImageIO
import QuickLookThumbnailing

private struct SendableImage: @unchecked Sendable {
    let image: NSImage
}

private actor AsyncSemaphore {
    private var permits: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(value: Int) {
        self.permits = value
    }

    func acquire() async {
        if permits > 0 {
            permits -= 1
            return
        }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.resume()
        } else {
            permits += 1
        }
    }
}

final class ThumbnailLoader: @unchecked Sendable {
    private let engine: FolioEngine
    private let memoryCache = NSCache<NSString, NSImage>()
    private let generationLimiter = AsyncSemaphore(value: 6)

    init(engine: FolioEngine) {
        self.engine = engine
        memoryCache.countLimit = 400
        memoryCache.totalCostLimit = 64 * 1024 * 1024
    }

    func cachedInMemory(for item: MediaItem, maxPixelSize: Int) -> NSImage? {
        memoryCache.object(forKey: cacheKey(item: item, maxPixelSize: maxPixelSize))
    }

    func loadThumbnail(for item: MediaItem, maxPixelSize: Int) async -> NSImage? {
        let key = cacheKey(item: item, maxPixelSize: maxPixelSize)
        if let hit = memoryCache.object(forKey: key) {
            return hit
        }

        let boxed: SendableImage? = await Task.detached(priority: .userInitiated) { [engine, memoryCache, generationLimiter] in
            if Task.isCancelled { return nil }

            // 1. Check Rust disk cache
            if let data = engine.getCachedThumbnail(
                path: item.path,
                modifiedUnix: item.modifiedUnix,
                sizeBytes: item.sizeBytes,
                maxPx: UInt32(maxPixelSize)
            ), let image = NSImage(data: data) {
                memoryCache.setObject(image, forKey: key, cost: data.count)
                return SendableImage(image: image)
            }

            if Task.isCancelled { return nil }

            await generationLimiter.acquire()
            defer { Task { await generationLimiter.release() } }

            if Task.isCancelled { return nil }

            // 2. Generate thumbnail by kind
            let generated: NSImage?
            switch item.kind {
            case .folder:
                return nil
            case .image:
                generated = Self.generateImageThumbnail(path: item.path, maxPixelSize: maxPixelSize)
            case .video:
                generated = await Self.generateVideoThumbnail(path: item.path, maxPixelSize: maxPixelSize)
            case .audio:
                generated = Self.generateAudioArtwork(engine: engine, path: item.path, maxPixelSize: maxPixelSize)
            }

            guard let image = generated else { return nil }

            let encoded = Self.encodeJPEG(image: image)
            let cost = encoded?.count ?? (maxPixelSize * maxPixelSize * 4)
            memoryCache.setObject(image, forKey: key, cost: cost)

            if let encoded {
                engine.putCachedThumbnail(
                    path: item.path,
                    modifiedUnix: item.modifiedUnix,
                    sizeBytes: item.sizeBytes,
                    maxPx: UInt32(maxPixelSize),
                    data: encoded
                )
            }

            return SendableImage(image: image)
        }.value
        return boxed?.image
    }

    private func cacheKey(item: MediaItem, maxPixelSize: Int) -> NSString {
        "\(item.path)|\(item.modifiedUnix)|\(item.sizeBytes)|\(maxPixelSize)" as NSString
    }

    private static func generateImageThumbnail(path: String, maxPixelSize: Int) -> NSImage? {
        let url = URL(fileURLWithPath: path)
        let sourceOpts: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOpts as CFDictionary) else {
            return nil
        }

        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]

        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) {
            return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        }

        // Fallback to QuickLook for exotic formats
        return nil
    }

    private static func generateVideoThumbnail(path: String, maxPixelSize: Int) async -> NSImage? {
        let url = URL(fileURLWithPath: path)
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixelSize, height: maxPixelSize)

        let times: [CMTime] = [
            CMTime(seconds: 0.5, preferredTimescale: 600),
            CMTime.zero
        ]

        for time in times {
            if let cgImage = try? await generator.image(at: time).image {
                return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
            }
        }

        // Fallback to QuickLookThumbnailing for formats like MKV/WebM/AVI if a QL plugin exists
        return await generateQuickLookThumbnail(url: url, maxPixelSize: maxPixelSize)
    }

    private static func generateQuickLookThumbnail(url: URL, maxPixelSize: Int) async -> NSImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: maxPixelSize, height: maxPixelSize),
            scale: 1.0,
            representationTypes: .thumbnail
        )
        return await withCheckedContinuation { continuation in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
                continuation.resume(returning: rep?.nsImage)
            }
        }
    }

    private static func generateAudioArtwork(engine: FolioEngine, path: String, maxPixelSize: Int) -> NSImage? {
        guard let raw = engine.extractAudioArtwork(path: path), !raw.isEmpty else {
            return nil
        }
        guard let source = CGImageSourceCreateWithData(raw as CFData, nil) else {
            return NSImage(data: raw)
        }
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        if let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) {
            return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        }
        return NSImage(data: raw)
    }

    private static func encodeJPEG(image: NSImage) -> Data? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return nil
        }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82])
    }
}
