import AppKit
import Security
import VLCBridge

enum LegacyVideo {
    // Only the compatibility formats can trigger a library load after AVFoundation fails.
    static func supports(_ url: URL) -> Bool {
        ["avi", "flv", "mp4", "wmv"].contains(url.pathExtension.lowercased())
    }

    private static let engine = loadEngine()

    private static func loadEngine() -> OpaquePointer? {
        let configured = UserDefaults.standard.string(forKey: "VLCApplicationPath")
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
        let installed = [
            URL(fileURLWithPath: "/Applications/VLC.app", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications/VLC.app"),
        ]
        var requirement: SecRequirement?
        let identity = #"identifier "org.videolan.vlc" and anchor apple generic and certificate leaf[subject.OU] = "75GAHG3SZQ""#
        guard SecRequirementCreateWithString(identity as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return nil }
        for url in (configured.map { [$0] } ?? []) + installed {
            var code: SecStaticCode?
            guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
                  SecStaticCodeCheckValidity(code, [], requirement) == errSecSuccess else { continue }
            let directory = url.appendingPathComponent("Contents/MacOS/lib", isDirectory: true)
            if let engine = directory.path.withCString({ luna_vlc_open($0) }) { return engine }
        }
        return nil
    }

    struct Track {
        let video: Bool
        let codec: String
        let width: Int
        let height: Int
        let fps: Double
        let channels: UInt32
        let sampleRate: UInt32
    }

    struct Info {
        let duration: Double?
        let tracks: [Track]
    }

    private final class Tracks {
        var values: [Track] = []
    }

    private static func inspect(_ engine: OpaquePointer, _ url: URL) -> Info? {
        let tracks = Tracks()
        let milliseconds = url.path.withCString {
            luna_vlc_inspect(engine, $0, { context, value in
                guard let context, let value = value?.pointee else { return }
                Unmanaged<Tracks>.fromOpaque(context).takeUnretainedValue().values.append(Track(
                    video: value.type == 1,
                    codec: value.description.map { String(cString: $0) } ?? "未知",
                    width: Int(value.width), height: Int(value.height), fps: value.frame_rate,
                    channels: value.channels, sampleRate: value.sample_rate
                ))
            }, Unmanaged.passUnretained(tracks).toOpaque())
        }
        guard tracks.values.contains(where: \.video) else { return nil }
        return Info(duration: milliseconds >= 0 ? Double(milliseconds) / 1000 : nil, tracks: tracks.values)
    }

    static func metadata(_ url: URL) async -> Info? {
        guard supports(url), !Task.isCancelled else { return nil }
        return await Task.detached(priority: .utility) {
            guard let engine else { return nil }
            return inspect(engine, url)
        }.value
    }

    static func thumbnail(_ url: URL, edge: Int) async -> MediaRaster? {
        guard supports(url), !Task.isCancelled else { return nil }
        return await Task.detached(priority: .utility) {
            guard let engine, let info = inspect(engine, url),
                  let track = info.tracks.first(where: \.video), track.width > 0, track.height > 0 else { return nil }
            let scale = Double(min(512, max(1, edge))) / Double(max(track.width, track.height))
            let width = max(1, Int((Double(track.width) * scale).rounded()))
            let height = max(1, Int((Double(track.height) * scale).rounded()))
            let rowBytes = width * 4
            var pixels = Data(count: rowBytes * height)
            let decoded = pixels.withUnsafeMutableBytes { bytes in
                url.path.withCString {
                    luna_vlc_poster(engine, $0, UInt32(width), UInt32(height),
                                    bytes.bindMemory(to: UInt8.self).baseAddress)
                }
            }
            let image: CGImage?
            if decoded, let provider = CGDataProvider(data: pixels as CFData),
               let space = CGColorSpace(name: CGColorSpace.sRGB) {
                image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                bytesPerRow: rowBytes, space: space,
                                bitmapInfo: [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)],
                                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
            } else {
                image = nil
            }
            return MediaRaster(image: image, duration: info.duration)
        }.value
    }

    // Stopping VLC may wait for the embed view to detach on the main thread.
    // Serialize native player commands on a worker and retain the view until stop returns.
    final class Playback: @unchecked Sendable {
        private static let queue = DispatchQueue(label: "local.lumaview.vlc-playback", qos: .userInitiated)
        let view: NSView
        private var player: OpaquePointer?

        @MainActor init() {
            view = NSView()
            view.wantsLayer = true
            view.layer?.backgroundColor = NSColor.black.cgColor
        }

        func start(_ url: URL, speed: Float, volume: Float, muted: Bool) async -> Bool {
            await withCheckedContinuation { reply in
                Self.queue.async { [self] in
                    guard let engine = LegacyVideo.engine else { reply.resume(returning: false); return }
                    let drawable = Unmanaged.passUnretained(view).toOpaque()
                    player = url.path.withCString {
                        luna_vlc_play(engine, $0, drawable, speed, Int32((volume * 100).rounded()), muted)
                    }
                    reply.resume(returning: player != nil)
                }
            }
        }

        func state() async -> LunaVLCState? {
            await withCheckedContinuation { reply in
                Self.queue.async { [self] in reply.resume(returning: player.map(luna_vlc_state)) }
            }
        }

        func pause(_ paused: Bool) { perform { luna_vlc_pause($0, paused) } }
        func seek(_ seconds: Double) { perform { luna_vlc_seek($0, Int64((seconds * 1000).rounded())) } }
        func speed(_ value: Float) { perform { luna_vlc_speed($0, value) } }
        func volume(_ value: Float, muted: Bool) {
            perform { luna_vlc_volume($0, Int32((value * 100).rounded()), muted) }
        }

        func stop() {
            Self.queue.async { [self] in
                if let player { luna_vlc_stop(player) }
                player = nil
            }
        }

        private func perform(_ command: @escaping @Sendable (OpaquePointer) -> Void) {
            Self.queue.async { [self] in
                if let player { command(player) }
            }
        }
    }
}
