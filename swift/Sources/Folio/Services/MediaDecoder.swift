import AppKit
import AVFoundation
import CoreMedia
import ImageIO

struct LoadedImage: @unchecked Sendable {
    let image: NSImage
    let pixelSize: CGSize
    let isAnimated: Bool
}

struct EnrichedMetadata: @unchecked Sendable {
    let base: ItemMetadata
    let width: Int?
    let height: Int?
    let durationSeconds: Double?
    let videoCodec: String?
    let audioCodec: String?
    let bitrateKbps: Int?
}

final class MediaDecoder: @unchecked Sendable {
    private let engine: FolioEngine
    private let lock = NSLock()
    private var fullImageCache: [String: LoadedImage] = [:]
    private var cacheOrder: [String] = []
    private let maxCachedFullImages = 4

    init(engine: FolioEngine) {
        self.engine = engine
    }

    func cachedFullImage(for path: String) -> LoadedImage? {
        lock.lock()
        defer { lock.unlock() }
        return fullImageCache[path]
    }

    func loadFullImage(path: String) async -> LoadedImage? {
        if let cached = cachedFullImage(for: path) {
            return cached
        }

        let loaded: LoadedImage? = await Task.detached(priority: .userInitiated) {
            Self.decodeFullImage(path: path)
        }.value

        if let loaded {
            storeInCache(path: path, image: loaded)
        }
        return loaded
    }

    func prefetchImages(paths: [String]) {
        for path in paths {
            if cachedFullImage(for: path) != nil { continue }
            Task.detached(priority: .utility) { [weak self] in
                guard let self else { return }
                if let loaded = Self.decodeFullImage(path: path) {
                    self.storeInCache(path: path, image: loaded)
                }
            }
        }
    }

    private struct SendableArtwork: @unchecked Sendable {
        let image: NSImage
    }

    func loadAudioArtwork(path: String) async -> NSImage? {
        let boxed: SendableArtwork? = await Task.detached(priority: .userInitiated) { [engine] in
            if let data = engine.extractAudioArtwork(path: path), let image = NSImage(data: data) {
                return SendableArtwork(image: image)
            }
            // Fallback: check AVAsset commonMetadata for M4A/MP3 artwork
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            if let items = try? await asset.load(.commonMetadata) {
                for item in items where item.commonKey == .commonKeyArtwork {
                    if let data = try? await item.load(.dataValue), let image = NSImage(data: data) {
                        return SendableArtwork(image: image)
                    }
                }
            }
            return nil
        }.value
        return boxed?.image
    }

    func loadEnrichedMetadata(for item: MediaItem) async -> EnrichedMetadata {
        let base = await Task.detached(priority: .userInitiated) { [engine] in
            engine.readItemMetadata(path: item.path)
        }.value

        var width = base.width.map { Int($0) }
        var height = base.height.map { Int($0) }
        var duration = base.audio?.durationSecs
        var videoCodec: String? = nil
        var audioCodec: String? = base.audio?.codec
        var bitrateKbps: Int? = base.audio?.bitrateKbps.map { Int($0) }

        if item.kind == .image && (width == nil || height == nil) {
            let url = URL(fileURLWithPath: item.path)
            if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
               let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
                if let w = props[kCGImagePropertyPixelWidth] as? Int,
                   let h = props[kCGImagePropertyPixelHeight] as? Int {
                    width = w
                    height = h
                }
            }
        } else if item.kind == .video || item.kind == .audio {
            let asset = AVURLAsset(url: URL(fileURLWithPath: item.path))
            if duration == nil, let cmDur = try? await asset.load(.duration) {
                let secs = CMTimeGetSeconds(cmDur)
                if secs.isFinite && secs > 0 {
                    duration = secs
                }
            }
            if item.kind == .video, let tracks = try? await asset.loadTracks(withMediaType: .video), let track = tracks.first {
                if let size = try? await track.load(.naturalSize),
                   let transform = try? await track.load(.preferredTransform) {
                    let transformed = size.applying(transform)
                    width = Int(abs(transformed.width).rounded())
                    height = Int(abs(transformed.height).rounded())
                }
                if let rate = try? await track.load(.estimatedDataRate), rate > 0 {
                    bitrateKbps = Int((rate / 1000.0).rounded())
                }
                if let descs = try? await track.load(.formatDescriptions), let desc = descs.first {
                    let subType = CMFormatDescriptionGetMediaSubType(desc)
                    videoCodec = Self.fourCCString(subType)
                }
            }
            if audioCodec == nil, let tracks = try? await asset.loadTracks(withMediaType: .audio), let track = tracks.first {
                if let descs = try? await track.load(.formatDescriptions), let desc = descs.first {
                    let subType = CMFormatDescriptionGetMediaSubType(desc)
                    audioCodec = Self.fourCCString(subType)
                }
                if bitrateKbps == nil, let rate = try? await track.load(.estimatedDataRate), rate > 0 {
                    bitrateKbps = Int((rate / 1000.0).rounded())
                }
            }
        }

        return EnrichedMetadata(
            base: base,
            width: width,
            height: height,
            durationSeconds: duration,
            videoCodec: videoCodec,
            audioCodec: audioCodec,
            bitrateKbps: bitrateKbps
        )
    }

    private func storeInCache(path: String, image: LoadedImage) {
        lock.lock()
        defer { lock.unlock() }
        if fullImageCache[path] == nil {
            cacheOrder.append(path)
        }
        fullImageCache[path] = image
        while cacheOrder.count > maxCachedFullImages {
            let oldest = cacheOrder.removeFirst()
            fullImageCache.removeValue(forKey: oldest)
        }
    }

    private static func decodeFullImage(path: String) -> LoadedImage? {
        let url = URL(fileURLWithPath: path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return nil
        }

        let frameCount = CGImageSourceGetCount(source)
        let ext = url.pathExtension.lowercased()
        let isAnimated = frameCount > 1 && (ext == "gif" || ext == "webp" || ext == "png")

        if isAnimated, let animated = NSImage(contentsOf: url) {
            return LoadedImage(image: animated, pixelSize: animated.size, isAnimated: true)
        }

        // Respect EXIF orientation by reading pixel dimensions and applying transform
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = (props?[kCGImagePropertyOrientation] as? UInt32) ?? 1

        let decodeOpts: [CFString: Any] = [
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceShouldAllowFloat: false
        ]

        guard let cgImage = CGImageSourceCreateImageAtIndex(source, 0, decodeOpts as CFDictionary) else {
            return nil
        }

        let oriented = applyOrientation(cgImage, orientation: orientation) ?? cgImage
        let size = CGSize(width: oriented.width, height: oriented.height)
        let nsImage = NSImage(cgImage: oriented, size: NSSize(width: size.width, height: size.height))
        return LoadedImage(image: nsImage, pixelSize: size, isAnimated: false)
    }

    private static func applyOrientation(_ image: CGImage, orientation: UInt32) -> CGImage? {
        guard orientation != 1 else { return image }

        let width = image.width
        let height = image.height
        let swapped = orientation >= 5 && orientation <= 8
        let targetWidth = swapped ? height : width
        let targetHeight = swapped ? width : height

        guard let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                data: nil,
                width: targetWidth,
                height: targetHeight,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return image
        }

        var transform = CGAffineTransform.identity
        switch orientation {
        case 2: // Flip horizontal
            transform = transform.translatedBy(x: CGFloat(targetWidth), y: 0).scaledBy(x: -1, y: 1)
        case 3: // Rotate 180
            transform = transform.translatedBy(x: CGFloat(targetWidth), y: CGFloat(targetHeight)).rotated(by: .pi)
        case 4: // Flip vertical
            transform = transform.translatedBy(x: 0, y: CGFloat(targetHeight)).scaledBy(x: 1, y: -1)
        case 5: // Transpose
            transform = transform.translatedBy(x: CGFloat(targetWidth), y: CGFloat(targetHeight)).rotated(by: .pi / 2).scaledBy(x: -1, y: 1)
        case 6: // Rotate 90 CW
            transform = transform.translatedBy(x: 0, y: CGFloat(targetHeight)).rotated(by: -.pi / 2)
        case 7: // Transverse
            transform = transform.scaledBy(x: -1, y: 1).rotated(by: .pi / 2)
        case 8: // Rotate 90 CCW
            transform = transform.translatedBy(x: CGFloat(targetWidth), y: 0).rotated(by: .pi / 2)
        default:
            break
        }

        ctx.concatenate(transform)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    private static func fourCCString(_ code: FourCharCode) -> String {
        let chars: [UInt8] = [
            UInt8((code >> 24) & 0xff),
            UInt8((code >> 16) & 0xff),
            UInt8((code >> 8) & 0xff),
            UInt8(code & 0xff)
        ]
        let raw = String(bytes: chars, encoding: .ascii)?.trimmingCharacters(in: .whitespaces) ?? ""
        switch raw {
        case "avc1": return "H.264"
        case "hvc1", "hev1": return "HEVC (H.265)"
        case "av01": return "AV1"
        case "vp09": return "VP9"
        case "apch", "apcn", "apcs", "apco", "ap4h": return "ProRes"
        case "aac ": return "AAC"
        case "alac": return "ALAC"
        case "flac": return "FLAC"
        case "lpcm": return "PCM"
        case ".mp3": return "MP3"
        case "opus": return "Opus"
        default: return raw.isEmpty ? "Unknown" : raw.uppercased()
        }
    }
}
