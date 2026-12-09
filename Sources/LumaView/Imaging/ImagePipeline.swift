import AVFoundation
import Foundation

private struct RasterRequest: Hashable {
    let url: URL
    let edge: Int
    var video = false

    func decode() async -> MediaRaster? {
        if url.pathExtension.lowercased() == "livp" {
            return autoreleasepool {
                guard let source = try? LivePhotoArchive.thumbnailSource(url) else { return nil }
                return RasterDecoder.still(source, edge: edge)
            }
        }
        guard video else { return autoreleasepool { RasterDecoder.still(url, edge: edge) } }
        let asset = AVURLAsset(url: url)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.maximumSize = CGSize(width: edge, height: edge)
        generator.appliesPreferredTrackTransform = true
        let duration = try? await asset.load(.duration)
        let seconds = duration?.seconds
        let validDuration = seconds.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        let time = CMTime(seconds: min(1, (validDuration ?? 0) * 0.1), preferredTimescale: 600)
        let poster = try? await generator.image(at: time)
        if poster == nil, let fallback = await LegacyVideo.thumbnail(url, edge: edge) { return fallback }
        guard poster != nil || validDuration != nil else { return nil }
        return MediaRaster(image: poster?.image, duration: validDuration)
    }
}

private struct FileStamp: Equatable {
    let modification: Date
    let size: Int

    init?(url: URL) {
        guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let date = values.contentModificationDate, let bytes = values.fileSize else { return nil }
        modification = date
        size = bytes
    }
}

private final class RasterCacheEntry: NSObject {
    let stamp: FileStamp
    let value: MediaRaster
    init(_ stamp: FileStamp, _ value: MediaRaster) {
        self.stamp = stamp
        self.value = value
    }
}

/// NSCache is thread-safe. File attributes and decoding run on the limited worker lanes.
private final class VersionedRasterCache: @unchecked Sendable {
    private let entries = NSCache<NSString, RasterCacheEntry>()

    init(mebibytes: Int, count: Int) {
        entries.totalCostLimit = mebibytes * 1024 * 1024
        entries.countLimit = count
    }

    func read(_ request: RasterRequest) async -> MediaRaster? {
        let key = "\(request.edge)/\(request.video)/\(request.url.path)" as NSString
        // A fresh URL avoids reusing prefetched resource values after an external edit.
        let stamp = FileStamp(url: URL(fileURLWithPath: request.url.path))
        if let stamp, let entry = entries.object(forKey: key), entry.stamp == stamp {
            return entry.value
        }
        guard let decoded = await request.decode() else { return nil }
        if let stamp {
            let cost = decoded.image.map { $0.bytesPerRow * $0.height } ?? 1
            entries.setObject(RasterCacheEntry(stamp, decoded), forKey: key, cost: cost)
        }
        return decoded
    }
}

/// Coalesces callers for a key and drops queued work when its last visible client disappears.
private actor DecodeLane {
    private typealias Reply = CheckedContinuation<MediaRaster?, Never>
    private let limit: Int
    private let cache: VersionedRasterCache
    private let reservesDisplaySlot: Bool
    private var running = Set<RasterRequest>()
    private var foregroundRequests = Set<RasterRequest>()
    private var waiting: [RasterRequest] = []
    private var replies: [RasterRequest: [UUID: Reply]] = [:]

    init(limit: Int, reservesDisplaySlot: Bool = false, cache: VersionedRasterCache) {
        self.limit = limit
        self.reservesDisplaySlot = reservesDisplaySlot
        self.cache = cache
    }

    func value(_ request: RasterRequest, foreground: Bool) async -> MediaRaster? {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: nil)
                    return
                }
                replies[request, default: [:]][id] = continuation
                if !running.contains(request) {
                    if foreground {
                        foregroundRequests.insert(request)
                        waiting.removeAll { $0 == request }
                        waiting.insert(request, at: 0)
                    } else if !waiting.contains(request) {
                        waiting.append(request)
                    }
                }
                schedule()
            }
        } onCancel: {
            Task { await self.cancel(request, id: id) }
        }
    }

    private func cancel(_ request: RasterRequest, id: UUID) {
        replies[request]?.removeValue(forKey: id)?.resume(returning: nil)
        if replies[request]?.isEmpty == true {
            replies.removeValue(forKey: request)
            foregroundRequests.remove(request)
            waiting.removeAll { $0 == request }
        }
    }

    private func schedule() {
        while running.count < limit, let request = waiting.first {
            let foreground = foregroundRequests.contains(request)
            if reservesDisplaySlot && !foreground && running.count >= limit - 1 { return }
            waiting.removeFirst()
            foregroundRequests.remove(request)
            running.insert(request)
            let priority: TaskPriority = foreground || !reservesDisplaySlot ? .userInitiated : .utility
            Task.detached(priority: priority) { [cache] in
                let result = await cache.read(request)
                await self.finish(request, result)
            }
        }
    }

    private func finish(_ request: RasterRequest, _ result: MediaRaster?) {
        running.remove(request)
        if let listeners = replies.removeValue(forKey: request) {
            for continuation in listeners.values { continuation.resume(returning: result) }
        }
        schedule()
    }
}

@MainActor
final class ImagePipeline {
    static let shared = ImagePipeline()
    private let display = DecodeLane(limit: 2, reservesDisplaySlot: true, cache: VersionedRasterCache(mebibytes: 256, count: 24))
    private let thumbnails = DecodeLane(limit: 3, cache: VersionedRasterCache(mebibytes: 48, count: 768))
    private var preloadTasks: [Task<Void, Never>] = []
    static let previewEdge = 2048

    /// The preview is shared with the viewer's first paint. Only the two adjacent stills are requested.
    func preload(_ urls: [URL]) {
        preloadTasks.forEach { $0.cancel() }
        preloadTasks = urls.prefix(2).map { url in
            Task(priority: .utility) {
                _ = await display.value(RasterRequest(url: url, edge: Self.previewEdge), foreground: false)
            }
        }
    }

    func image(_ url: URL, edge: Int) async -> MediaRaster? {
        await display.value(RasterRequest(url: url, edge: edge), foreground: true)
    }

    func thumbnail(_ url: URL, video: Bool) async -> MediaRaster? {
        await thumbnails.value(RasterRequest(url: url, edge: 256, video: video), foreground: false)
    }
}
