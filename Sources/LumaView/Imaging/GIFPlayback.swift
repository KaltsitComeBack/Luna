import CoreGraphics
import Foundation

/// Keep the same decoder across visibility changes so finite loops retain their pass count.
@MainActor
final class GIFPlayback {
    private let frames: GIFFrames
    private let display: (CGImage) -> Void
    private var visible = false
    private var finished = false
    private var task: Task<Void, Never>?
    private var deadline: ContinuousClock.Instant?
    private var remaining: Duration = .zero
    private var pending: (CGImage, TimeInterval)?

    init(frames: GIFFrames, display: @escaping (CGImage) -> Void) {
        self.frames = frames
        self.display = display
    }

    deinit { task?.cancel() }

    func setVisible(_ value: Bool) {
        guard visible != value, !finished else { return }
        visible = value
        if visible {
            advance()
        } else if let deadline {
            remaining = max(.zero, ContinuousClock.now.duration(to: deadline))
            task?.cancel()
            task = nil
            self.deadline = nil
        }
    }

    private func advance() {
        guard visible, task == nil else { return }
        if let (image, delay) = pending {
            pending = nil
            display(image)
            remaining = .seconds(delay)
        }
        let target = ContinuousClock.now + remaining
        deadline = target
        task = Task { [weak self, frames] in
            do { try await Task.sleep(until: target, clock: .continuous) } catch { return }
            guard !Task.isCancelled else { return }
            // Once decoding starts, keep its result if the window disappears mid-frame.
            self?.deadline = nil
            let frame = await frames.next()
            guard let self, !Task.isCancelled else { return }
            self.task = nil
            guard let frame else { self.finished = true; return }
            self.pending = frame
            self.advance()
        }
    }
}
