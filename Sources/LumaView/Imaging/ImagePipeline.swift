import AVFoundation
import Darwin
import Foundation

private struct RasterRequest: Hashable {
    let url: URL
    let edge: Int
    let revision: UInt64
    var video = false

    var key: NSString { "\(revision)/\(edge)/\(video)/\(url.path)" as NSString }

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
    private let normalBudget: Int
    private let lock = NSLock()
    private var revision: UInt64 = 0

    init(mebibytes: Int, count: Int) {
        normalBudget = mebibytes * 1024 * 1024
        entries.totalCostLimit = normalBudget
        entries.countLimit = count
    }

    func configure(revision: UInt64, constrained: Bool) {
        lock.withLock {
            if revision != self.revision { entries.removeAllObjects() }
            self.revision = revision
            entries.totalCostLimit = constrained ? normalBudget / 4 : normalBudget
        }
    }

    func cached(_ request: RasterRequest) async -> MediaRaster? {
        guard let entry = entries.object(forKey: request.key),
              entry.stamp == FileStamp(url: request.url) else { return nil }
        return entry.value
    }

    func read(_ request: RasterRequest) async -> (MediaRaster?, FileStamp?) {
        let stamp = FileStamp(url: request.url)
        if let stamp, let entry = entries.object(forKey: request.key), entry.stamp == stamp {
            return (entry.value, nil)
        }
        return (await request.decode(), stamp)
    }

    func store(_ value: MediaRaster, stamp: FileStamp, for request: RasterRequest) {
        let cost = value.image.map { $0.bytesPerRow * $0.height } ?? 1
        lock.withLock {
            guard request.revision == revision, cost <= entries.totalCostLimit else { return }
            entries.setObject(RasterCacheEntry(stamp, value), forKey: request.key, cost: cost)
        }
    }
}

/// Coalesces callers for a key and drops queued work when its last visible client disappears.
private actor DecodeLane {
    private typealias Reply = CheckedContinuation<MediaRaster?, Never>
    private let limit: Int
    nonisolated let cache: VersionedRasterCache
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
        // A warm frame can be returned even when both workers are still decoding
        // previous selections. Validate its stamp off the actor before bypassing the queue.
        if foreground, running.count >= limit, !running.contains(request),
           let hit = await cache.cached(request) { return hit }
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
                let (result, stamp) = await cache.read(request)
                await self.finish(request, result, stamp: stamp)
            }
        }
    }

    private func finish(_ request: RasterRequest, _ result: MediaRaster?, stamp: FileStamp?) {
        running.remove(request)
        if let listeners = replies.removeValue(forKey: request) {
            // ImageIO may finish after every client has moved on. Only retain wanted frames.
            if let result, let stamp { cache.store(result, stamp: stamp, for: request) }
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
    private let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.normal, .warning, .critical], queue: .main)
    private var constrained = false
    private var preloadTask: Task<Void, Never>?
    private var lastPreload: ContinuousClock.Instant?
    private var revision: UInt64 = 0
    static let previewEdge = 2048

    init() {
        pressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.updateMemoryPressure(self.pressure.data)
            }
        }
        pressure.activate()
    }

    deinit { pressure.cancel() }

    func updateMemoryPressure(_ level: DispatchSource.MemoryPressureEvent) {
        constrained = !level.intersection([.warning, .critical]).isEmpty
        if constrained { invalidate() }
        else { configureCaches() }
    }

    private func configureCaches() {
        display.cache.configure(revision: revision, constrained: constrained)
        thumbnails.cache.configure(revision: revision, constrained: constrained)
    }

    // Fence both cache hits and in-flight requests from before a manual reload.
    func invalidate() {
        preload([])
        revision &+= 1
        configureCaches()
    }

    /// The preview is shared with the viewer's first paint. Only the two adjacent stills are requested.
    func preload(_ urls: [URL]) {
        preloadTask?.cancel()
        guard !urls.isEmpty, !constrained else { lastPreload = nil; return }
        let now = ContinuousClock.now
        let rapid = lastPreload.map { now - $0 < .milliseconds(90) } ?? false
        lastPreload = now
        preloadTask = Task(priority: .utility) { [display, revision] in
            for (index, url) in urls.prefix(2).enumerated() {
                if rapid && index == 1 {
                    do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                }
                guard !Task.isCancelled else { return }
                _ = await display.value(RasterRequest(url: url, edge: Self.previewEdge, revision: revision), foreground: false)
            }
        }
    }

    static let detailEdges = [3072, 4096, 6144, 8192]

    // Only zoom requests may reuse a larger bitmap. Keep navigation previews small.
    func cachedDetail(_ url: URL, edge: Int) async -> MediaRaster? {
        let generation = revision
        for tier in Self.detailEdges where tier >= edge {
            guard !Task.isCancelled, revision == generation else { return nil }
            let request = RasterRequest(url: url, edge: tier, revision: generation)
            if let hit = await display.cache.cached(request), generation == revision { return hit }
        }
        return nil
    }

    func image(_ url: URL, edge: Int) async -> MediaRaster? {
        await display.value(RasterRequest(url: url, edge: edge, revision: revision), foreground: true)
    }

    func thumbnail(_ url: URL, video: Bool) async -> MediaRaster? {
        await thumbnails.value(RasterRequest(url: url, edge: 256, revision: revision, video: video), foreground: false)
    }
}
