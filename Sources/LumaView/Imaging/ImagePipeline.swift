import AVFoundation
import Darwin
import Foundation

private struct RasterRequest: Hashable {
    let url: URL
    let edge: Int
    let revision: UInt64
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
    let device: dev_t
    let inode: ino_t
    let size: off_t
    let modified: Duration
    let changed: Duration

    init?(url: URL) {
        // One fresh lookup also catches atomic replacements that preserve size and mtime.
        var info = stat()
        guard url.withUnsafeFileSystemRepresentation({ path in
            guard let path else { return false }
            return stat(path, &info) == 0
        }) else { return nil }
        device = info.st_dev
        inode = info.st_ino
        size = info.st_size
        modified = .seconds(info.st_mtimespec.tv_sec) + .nanoseconds(info.st_mtimespec.tv_nsec)
        changed = .seconds(info.st_ctimespec.tv_sec) + .nanoseconds(info.st_ctimespec.tv_nsec)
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
        let key = "\(request.revision)/\(request.edge)/\(request.video)/\(request.url.path)" as NSString
        let stamp = FileStamp(url: request.url)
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
    private var revision: UInt64 = 0
    static let previewEdge = 2048

    // Fence both cache hits and in-flight requests from before a manual reload.
    func invalidate() {
        preload([])
        revision &+= 1
    }

    /// The preview is shared with the viewer's first paint. Only the two adjacent stills are requested.
    func preload(_ urls: [URL]) {
        preloadTasks.forEach { $0.cancel() }
        preloadTasks = urls.prefix(2).map { url in
            Task(priority: .utility) { [revision] in
                _ = await display.value(RasterRequest(url: url, edge: Self.previewEdge, revision: revision), foreground: false)
            }
        }
    }

    func image(_ url: URL, edge: Int) async -> MediaRaster? {
        await display.value(RasterRequest(url: url, edge: edge, revision: revision), foreground: true)
    }

    func thumbnail(_ url: URL, video: Bool) async -> MediaRaster? {
        await thumbnails.value(RasterRequest(url: url, edge: 256, revision: revision, video: video), foreground: false)
    }
}
