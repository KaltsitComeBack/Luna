import AVFoundation
import Combine
import Foundation

/// Owns the timeline for flat playback, panorama and live photos.
@MainActor
final class VideoSession: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var item: AVPlayerItem?
    @Published private(set) var fallback: LegacyVideo.Playback?
    @Published private(set) var frameRevision: UInt64 = 0
    @Published private(set) var isReady = false
    @Published private(set) var isPlaying = false
    @Published private(set) var failure: String?
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var speed: Float = 1
    @Published private(set) var volume: Float = 1
    @Published private(set) var muted = false

    private var itemObservation: NSKeyValueObservation?
    private var timeControlObservation: NSKeyValueObservation?
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var failureObserver: NSObjectProtocol?
    private var preparing: Task<Void, Never>?
    private var fallbackPolling: Task<Void, Never>?
    private var fallbackURL: URL?
    private var fallbackSeekable = false
    private var loadingAsset: AVURLAsset?
    private var generation: UInt64 = 0
    private var seekRevision: UInt64 = 0
    private var pendingSeek: Double?
    private var reachedEnd = false
    private var failureHandler: (@MainActor (String) -> Void)?

    func open(_ url: URL, allowFallback: Bool = false, onEnd: (@MainActor () -> Void)? = nil,
              onFailure: (@MainActor (String) -> Void)? = nil) {
        close()
        failureHandler = onFailure
        let ticket = generation
        let alternative = allowFallback && LegacyVideo.supports(url) ? url : nil
        let asset = AVURLAsset(url: url)
        loadingAsset = asset
        preparing = Task { [weak self] in
            do {
                let playable = try await asset.load(.isPlayable)
                let tracks = try await asset.loadTracks(withMediaType: .video)
                var hasPlayableVideo = false
                for track in tracks {
                    try Task.checkCancellation()
                    if try await track.load(.isPlayable) {
                        hasPlayableVideo = true
                        break
                    }
                }
                guard let self, !Task.isCancelled, self.generation == ticket else { return }
                guard playable, hasPlayableVideo else {
                    self.handleNativeFailure("系统无法播放此文件的视频轨道。", alternative: alternative)
                    return
                }
                self.install(AVPlayerItem(asset: asset), ticket: ticket, alternative: alternative, onEnd: onEnd)
            } catch {
                guard let self, !Task.isCancelled, self.generation == ticket else { return }
                self.handleNativeFailure(error.localizedDescription, alternative: alternative)
            }
        }
    }

    private func install(_ item: AVPlayerItem, ticket: UInt64, alternative: URL?,
                         onEnd: (@MainActor () -> Void)?) {
        player.replaceCurrentItem(with: item)
        self.item = item
        itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.generation == ticket, self.item === item else { return }
                switch item.status {
                case .readyToPlay:
                    guard !self.isReady else { return }
                    self.isReady = true
                    self.updateDuration(item)
                    self.player.defaultRate = self.speed
                    self.player.play()
                case .failed:
                    self.handleNativeFailure(item.error?.localizedDescription, alternative: alternative)
                default: break
                }
            }
        }
        timeControlObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) {
            [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.generation == ticket, self.item === item else { return }
                self.isPlaying = self.player.timeControlStatus != .paused
            }
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 4), queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == ticket, self.item === item else { return }
                let seconds = self.player.currentTime().seconds
                if self.pendingSeek == nil, seconds.isFinite { self.elapsed = max(0, seconds) }
                if self.duration <= 0 { self.updateDuration(item) }
            }
        }
        let center = NotificationCenter.default
        endObserver = center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) {
            [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == ticket, self.item === item else { return }
                self.reachedEnd = true
                onEnd?()
            }
        }
        failureObserver = center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) {
            [weak self] notification in
            let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor in
                guard let self, self.generation == ticket, self.item === item else { return }
                self.handleNativeFailure((error ?? item.error)?.localizedDescription, alternative: alternative)
            }
        }
    }

    private func handleNativeFailure(_ message: String?, alternative: URL?) {
        guard let alternative else { reportFailure(message); return }
        detachNative()
        fallbackURL = alternative
        let backend = LegacyVideo.Playback()
        fallback = backend
        startFallback(backend, url: alternative, at: elapsed, nativeMessage: message)
    }

    private func startFallback(_ backend: LegacyVideo.Playback, url: URL, at position: Double = 0,
                               nativeMessage: String? = nil, pauseWhenReady: Bool = false) {
        let ticket = generation
        let settings = (speed, volume, muted)
        fallbackPolling?.cancel()
        reachedEnd = false
        isReady = false
        isPlaying = false
        fallbackSeekable = false
        fallbackPolling = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let started = await backend.start(url, speed: settings.0, volume: settings.1, muted: settings.2)
            guard !Task.isCancelled, self?.generation == ticket else { return }
            guard started else {
                let prefix = nativeMessage.map { $0 + "\n" } ?? ""
                self?.reportFailure(prefix + "无法启动备用解码器。需要可用的 VLC 3。")
                return
            }
            let deadline = ContinuousClock.now + .seconds(12)
            while !Task.isCancelled {
                let revision = self?.seekRevision
                guard let state = await backend.state() else { return }
                guard !Task.isCancelled, let self, self.generation == ticket else { return }
                if state.failed || (!self.isReady && ContinuousClock.now >= deadline) || (state.ended && !self.isReady) {
                    backend.stop()
                    self.reportFailure("备用解码器无法显示此文件的视频轨道。")
                    return
                }
                self.fallbackSeekable = state.seekable
                // @Published also emits for identical values. Keep polling for seeks and
                // failures, but avoid invalidating the viewer on each idle sample.
                let duration = Double(state.duration_ms) / 1000
                if duration > 0, self.duration != duration { self.duration = duration }
                if revision == self.seekRevision, state.time_ms >= 0 {
                    self.pendingSeek = nil
                    let elapsed = Double(state.time_ms) / 1000
                    if self.elapsed != elapsed { self.elapsed = elapsed }
                }
                if self.isPlaying != state.playing { self.isPlaying = state.playing }
                if state.ready && !self.isReady {
                    self.isReady = true
                    backend.volume(self.volume, muted: self.muted)
                    backend.speed(self.speed)
                    if position > 0 { self.seek(to: position) }
                    if pauseWhenReady { backend.pause(true) }
                }
                if state.ended {
                    self.elapsed = self.duration
                    self.reachedEnd = true
                    self.isPlaying = false
                    backend.stop()
                    return
                }
                try? await Task.sleep(for: .milliseconds(125))
            }
        }
    }

    private func reportFailure(_ message: String?) {
        player.pause()
        isReady = false
        isPlaying = false
        let message = message ?? "无法继续播放此视频。"
        failure = message
        failureHandler?(message)
    }

    private func updateDuration(_ item: AVPlayerItem) {
        let seconds = item.duration.seconds
        if seconds.isFinite, seconds > 0 { duration = seconds }
    }

    func togglePlayback() {
        guard isReady else { return }
        if let fallback {
            if reachedEnd { restart() } else { fallback.pause(isPlaying) }
            return
        }
        if player.timeControlStatus != .paused {
            player.pause()
        } else {
            if reachedEnd || (duration > 0 && (pendingSeek ?? player.currentTime().seconds) >= duration) {
                seek(to: 0)
            }
            player.play()
        }
    }

    func seek(by offset: Double) {
        // Successive key presses can arrive before the decoder presents the requested frame.
        let position = pendingSeek ?? (fallback == nil ? player.currentTime().seconds : elapsed)
        seek(to: position + offset)
    }

    func seek(to seconds: Double) {
        guard isReady, seconds.isFinite, duration > 0 else { return }
        let target = min(max(0, seconds), duration)
        if let fallback {
            if reachedEnd, let fallbackURL {
                startFallback(fallback, url: fallbackURL, at: target, pauseWhenReady: true)
            } else if fallbackSeekable {
                seekRevision &+= 1
                pendingSeek = target
                fallback.seek(target)
            }
            return
        }
        reachedEnd = false
        seekRevision &+= 1
        let revision = seekRevision
        pendingSeek = target
        elapsed = target
        let time = CMTime(seconds: elapsed, preferredTimescale: 600)
        let ticket = generation
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] completed in
            Task { @MainActor in
                guard let self, self.generation == ticket, self.seekRevision == revision else { return }
                self.pendingSeek = nil
                if completed { self.frameRevision &+= 1 }
            }
        }
    }

    func restart() {
        guard isReady else { return }
        if let fallback {
            if reachedEnd, let fallbackURL {
                startFallback(fallback, url: fallbackURL)
            } else {
                fallback.seek(0)
                fallback.pause(false)
            }
            return
        }
        seek(to: 0)
        player.play()
    }

    func setSpeed(_ value: Float) {
        speed = value
        fallback?.speed(value)
        player.defaultRate = value
        if player.timeControlStatus != .paused { player.rate = value }
    }

    func setVolume(_ value: Double) {
        volume = Float(min(1, max(0, value)))
        player.volume = volume
        muted = false
        player.isMuted = false
        fallback?.volume(volume, muted: false)
    }

    func toggleMute() {
        if volume == 0 {
            setVolume(0.5)
            return
        }
        muted.toggle()
        player.isMuted = muted
        fallback?.volume(volume, muted: muted)
    }

    func close() {
        generation &+= 1
        failureHandler = nil
        preparing?.cancel()
        preparing = nil
        fallbackPolling?.cancel()
        fallbackPolling = nil
        fallback?.stop()
        fallback = nil
        fallbackURL = nil
        fallbackSeekable = false
        detachNative()
        reachedEnd = false
        failure = nil
        duration = 0
        elapsed = 0
    }

    private func detachNative() {
        seekRevision &+= 1
        pendingSeek = nil
        itemObservation?.invalidate()
        itemObservation = nil
        timeControlObservation?.invalidate()
        timeControlObservation = nil
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = nil
        if let failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
        failureObserver = nil
        player.pause()
        player.currentItem?.cancelPendingSeeks()
        player.replaceCurrentItem(with: nil)
        item = nil
        loadingAsset?.cancelLoading()
        loadingAsset = nil
        isPlaying = false
        isReady = false
    }
}
