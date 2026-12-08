import AppKit
import Vision
import VisionKit

@MainActor
final class CanvasTextRecognition: NSObject, ImageAnalysisOverlayViewDelegate {
    private weak var canvas: NSView?
    private var overlay: ImageAnalysisOverlayView?
    private var task: Task<Void, Never>?
    var imageRect: CGRect = .zero {
        didSet { if oldValue != imageRect { overlay?.setContentsRectNeedsUpdate() } }
    }
    var active: Bool { task != nil || overlay != nil }
    var selectedText: String { overlay?.selectedText ?? "" }

    func start(_ url: URL, preview: CGImage, orientation: CGImagePropertyOrientation,
               in canvas: NSView, finished: @escaping @MainActor (String?) -> Void) {
        stop()
        self.canvas = canvas
        let imageNeedsDetail = max(preview.width, preview.height) <= ImagePipeline.previewEdge
        task = Task { [weak self] in
            let task = Task.detached(priority: .userInitiated) {
                if imageNeedsDetail, !Task.isCancelled {
                    return RasterDecoder.still(url, edge: 4096)?.image ?? preview
                }
                return preview
            }
            let image = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            guard !Task.isCancelled, let self, let canvas = self.canvas else { return }
            defer {
                if !Task.isCancelled { self.task = nil }
            }
            do {
                if ImageAnalyzer.isSupported {
                    let analysis = try await ImageAnalyzer().analyze(image, orientation: orientation, configuration: .init(.text))
                    guard !Task.isCancelled else { return }
                    guard analysis.hasResults(for: .text) else {
                        self.task = nil
                        finished("未识别到文字")
                        return
                    }
                    let overlay = ImageAnalysisOverlayView(self)
                    overlay.frame = canvas.bounds
                    overlay.autoresizingMask = [.width, .height]
                    overlay.preferredInteractionTypes = .textSelection
                    overlay.analysis = analysis
                    overlay.selectableItemsHighlighted = true
                    canvas.addSubview(overlay)
                    self.overlay = overlay
                    self.task = nil
                    finished(nil)
                } else {
                    let text = try await Self.recognizeWithVision(image, orientation: orientation)
                    guard !Task.isCancelled else { return }
                    self.task = nil
                    if text.isEmpty { finished("未识别到文字") }
                    else {
                        self.showTranscript(text, in: canvas.window)
                        finished(nil)
                    }
                }
            } catch {
                if !Task.isCancelled {
                    self.task = nil
                    finished("无法识别文字")
                }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        overlay?.removeFromSuperview()
        overlay = nil
        canvas = nil
    }

    func contentsRect(for overlayView: ImageAnalysisOverlayView) -> CGRect {
        let bounds = overlayView.bounds
        guard let canvas, bounds.width > 0, bounds.height > 0 else { return .zero }
        let rect = overlayView.convert(imageRect, from: canvas)
        return CGRect(x: (rect.minX - bounds.minX) / bounds.width,
                      y: (rect.minY - bounds.minY) / bounds.height,
                      width: rect.width / bounds.width, height: rect.height / bounds.height)
    }

    func contentView(for overlayView: ImageAnalysisOverlayView) -> NSView? { canvas }

    nonisolated private static func recognizeWithVision(_ image: CGImage, orientation: CGImagePropertyOrientation) async throws -> String {
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.automaticallyDetectsLanguage = true
            try VNImageRequestHandler(cgImage: image, orientation: orientation).perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }
        return try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
    }

    private func showTranscript(_ text: String, in window: NSWindow?) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "识别的文字"
        alert.addButton(withTitle: "好")
        let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 380, height: 200))
        scroll.hasVerticalScroller = true
        let transcript = NSTextView(frame: scroll.bounds)
        transcript.isEditable = false
        transcript.string = text
        transcript.autoresizingMask = [.width]
        scroll.documentView = transcript
        alert.accessoryView = scroll
        alert.beginSheetModal(for: window)
    }
}
