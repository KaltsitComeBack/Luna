import AVFoundation
import Combine
import Foundation

/// Owns the timeline for flat playback, panorama and live photos.
@MainActor
final class VideoSession: ObservableObject {
    let player = AVPlayer()
    @Published private(set) var item: AVPlayerItem?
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
    private var loadingAsset: AVURLAsset?
    private var generation: UInt64 = 0
    private var reachedEnd = false
    private var failureHandler: (@MainActor (String) -> Void)?

    func open(_ url: URL, onEnd: (@MainActor () -> Void)? = nil,
              onFailure: (@MainActor (String) -> Void)? = nil) {
        close()
        failureHandler = onFailure
        let ticket = generation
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
                    self.reportFailure("系统无法播放此文件的视频轨道。")
                    return
                }
                self.install(AVPlayerItem(asset: asset), ticket: ticket, onEnd: onEnd)
            } catch {
                guard let self, !Task.isCancelled, self.generation == ticket else { return }
                self.reportFailure(error.localizedDescription)
            }
        }
    }

    private func install(_ item: AVPlayerItem, ticket: UInt64, onEnd: (@MainActor () -> Void)?) {
        player.replaceCurrentItem(with: item)
        self.item = item
        itemObservation = item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.generation == ticket else { return }
                switch item.status {
                case .readyToPlay:
                    guard !self.isReady else { return }
                    self.isReady = true
                    self.updateDuration(item)
                    self.player.defaultRate = self.speed
                    self.player.play()
                case .failed:
                    self.reportFailure(item.error?.localizedDescription)
                default: break
                }
            }
        }
        timeControlObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) {
            [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.generation == ticket else { return }
                self.isPlaying = self.player.timeControlStatus != .paused
            }
        }
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 4), queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == ticket else { return }
                let seconds = self.player.currentTime().seconds
                if seconds.isFinite { self.elapsed = max(0, seconds) }
                if self.duration <= 0 { self.updateDuration(item) }
            }
        }
        let center = NotificationCenter.default
        endObserver = center.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) {
            [weak self] _ in
            Task { @MainActor in
                guard let self, self.generation == ticket else { return }
                self.reachedEnd = true
                onEnd?()
            }
        }
        failureObserver = center.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) {
            [weak self] notification in
            let error = notification.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor in
                guard let self, self.generation == ticket else { return }
                self.reportFailure((error ?? item.error)?.localizedDescription)
            }
        }
    }

    private func reportFailure(_ message: String?) {
        player.pause()
        isReady = false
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
        if player.timeControlStatus != .paused {
            player.pause()
        } else {
            if reachedEnd { seek(to: 0) }
            player.play()
        }
    }

    func seek(to seconds: Double) {
        guard isReady, seconds.isFinite, duration > 0 else { return }
        reachedEnd = false
        elapsed = min(max(0, seconds), duration)
        let time = CMTime(seconds: elapsed, preferredTimescale: 600)
        let ticket = generation
        player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] completed in
            guard completed else { return }
            Task { @MainActor in
                guard let self, self.generation == ticket else { return }
                self.frameRevision &+= 1
            }
        }
    }

    func restart() {
        guard isReady else { return }
        seek(to: 0)
        player.play()
    }

    func setSpeed(_ value: Float) {
        speed = value
        player.defaultRate = value
        if player.timeControlStatus != .paused { player.rate = value }
    }

    func setVolume(_ value: Double) {
        volume = Float(min(1, max(0, value)))
        player.volume = volume
        muted = false
        player.isMuted = false
    }

    func toggleMute() {
        if volume == 0 {
            setVolume(0.5)
            return
        }
        muted.toggle()
        player.isMuted = muted
    }

    func close() {
        generation &+= 1
        failureHandler = nil
        preparing?.cancel()
        preparing = nil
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
        reachedEnd = false
        failure = nil
        duration = 0
        elapsed = 0
    }
}
