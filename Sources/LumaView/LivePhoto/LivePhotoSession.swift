import Combine
import Foundation
import os

@MainActor
final class LivePhotoSession: ObservableObject {
    private enum Playback {
        case once, held
    }

    let video = VideoSession()
    private let logger = Logger(subsystem: "local.lumaview.viewer", category: "LivePhoto")
    private(set) var url: URL?
    @Published private(set) var contents: LivePhotoContents?
    @Published private(set) var error: String?
    @Published private(set) var showingMotion = false
    private var loading: Task<Void, Never>?
    private var warmup: Task<Void, Never>?
    private var preparingMotion: Task<Void, Never>?
    private var motionReady = false
    private var playback: Playback?
    private var generation = 0

    func select(_ next: URL?) {
        guard next != url else { return }
        generation &+= 1
        let ticket = generation
        loading?.cancel()
        loading = nil
        warmup?.cancel()
        warmup = nil
        preparingMotion?.cancel()
        preparingMotion = nil
        motionReady = false
        stop()
        contents = nil
        error = nil
        url = next
        guard let next else { return }
        loading = Task { [weak self] in
            let worker = Task.detached(priority: .userInitiated) { try LivePhotoArchive.openStill(next) }
            let decoded = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
            guard let self, !Task.isCancelled, self.generation == ticket else { return }
            self.loading = nil
            switch decoded {
            case .success(let contents):
                self.contents = contents
                if self.playback != nil {
                    self.playIfRequested()
                } else {
                    self.warmup = Task { [weak self] in
                        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                        guard let self, self.generation == ticket, !Task.isCancelled else { return }
                        self.prepareMotion()
                    }
                }
            case .failure(let problem):
                self.error = problem.localizedDescription
                self.stop()
            }
        }
    }

    func playOnce() {
        guard contents != nil, playback == nil else { return }
        playback = .once
        playIfRequested()
    }

    func beginHold() {
        guard url != nil, error == nil || contents != nil, playback != .held else { return }
        stop()
        playback = .held
        logger.debug("Live Photo hold started")
        playIfRequested()
    }

    func endHold() {
        if playback == .held {
            logger.debug("Live Photo hold released")
            stop()
        }
    }

    private func prepareMotion() {
        guard let contents, !motionReady, preparingMotion == nil else { return }
        let priority: TaskPriority = playback == nil ? .utility : .userInitiated
        preparingMotion = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let worker = Task.detached(priority: priority) { try contents.prepareMotion() }
            let result = await withTaskCancellationHandler { await worker.result } onCancel: { worker.cancel() }
            guard let self, !Task.isCancelled, self.contents === contents else { return }
            self.preparingMotion = nil
            switch result {
            case .success:
                self.motionReady = true
                self.playIfRequested()
            case .failure(let problem):
                if self.playback != nil {
                    self.stop()
                    self.error = problem.localizedDescription
                }
            }
        }
    }

    private func playIfRequested() {
        guard let contents, playback != nil else { return }
        error = nil
        warmup?.cancel()
        warmup = nil
        guard motionReady else { prepareMotion(); return }
        showingMotion = true
        video.open(contents.motion, onEnd: { [weak self] in
            guard let self else { return }
            if self.playback == .held {
                self.video.restart()
            } else {
                self.stop()
            }
        }, onFailure: { [weak self] message in
            self?.stop()
            self?.error = message
        })
    }

    private func stop() {
        playback = nil
        showingMotion = false
        video.close()
    }
}
