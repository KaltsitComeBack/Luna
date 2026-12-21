import AppKit
import AVFoundation
import ImageIO
import SwiftUI

@MainActor
final class ImageControls: ObservableObject {
    @Published fileprivate(set) var zoomPercent: Int?
    @Published fileprivate(set) var canRecognizeText = false
    @Published fileprivate(set) var textRecognitionActive = false
    var selectedText: String { canvas?.recognizedSelection ?? "" }
    var hasSelectedText: Bool { !selectedText.isEmpty }
    fileprivate weak var canvas: RasterCanvasView?

    func fit() { canvas?.fit() }
    func actualSize() { canvas?.zoom(to: 1) }
    func zoomIn() { canvas?.zoom(by: 1.25) }
    func zoomOut() { canvas?.zoom(by: 0.8) }
    func rotateClockwise() { canvas?.rotate() }
    func recognizeText() { canvas?.toggleTextRecognition() }
    @discardableResult
    func closeText() -> Bool { canvas?.stopTextRecognition() == true }
}

struct ImageCanvas: NSViewRepresentable {
    let url: URL
    let controls: ImageControls
    var motionPlayer: AVPlayer?
    var accessibilityName: String?

    func makeNSView(context: Context) -> RasterCanvasView { RasterCanvasView(frame: .zero) }

    func updateNSView(_ view: RasterCanvasView, context: Context) {
        controls.canvas = view
        view.controls = controls
        view.open(url)
        if let accessibilityName { view.setAccessibilityLabel(accessibilityName) }
        view.setMotionPlayer(motionPlayer)
    }

    static func dismantleNSView(_ view: RasterCanvasView, coordinator: ()) {
        view.close()
    }
}

final class RasterCanvasView: NSView {
    weak var controls: ImageControls?
    private let spinner = NSProgressIndicator()
    private let message = NSTextField(labelWithString: "")
    private var url: URL?
    private(set) var bitmap: CGImage?
    private var original = CGSize.zero
    private var turns = 0
    private var fitted = true
    private var fixedScale: CGFloat = 1
    private var pan = CGPoint.zero
    private var dragStart: CGPoint?
    private var lastPublished: Int?
    private var displayedEdge = 0
    private var pendingEdge: Int?
    private var scalable = false
    private var animated = false
    private var loadTask: Task<Void, Never>?
    private var animation: GIFPlayback?
    private var detailTask: Task<Void, Never>?
    private var motionLayer: AVPlayerLayer?
    private var motionObservation: NSKeyValueObservation?
    private var textRecognition: CanvasTextRecognition?
    fileprivate var recognizedSelection: String { textRecognition?.selectedText ?? "" }
    private var canRecognizeText: Bool { bitmap != nil && !animated && motionLayer == nil }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        message.textColor = .secondaryLabelColor
        message.alignment = .center
        for child in [spinner as NSView, message as NSView] {
            addSubview(child)
            child.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                child.centerXAnchor.constraint(equalTo: centerXAnchor),
                child.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
    }

    required init?(coder: NSCoder) { return nil }

    func open(_ newURL: URL) {
        guard url != newURL else { return }
        close()
        url = newURL
        turns = 0
        fitted = true
        pan = .zero
        message.stringValue = ""
        DispatchQueue.main.async { [weak self] in
            guard let self, self.url == newURL, self.bitmap == nil, self.controls?.canvas === self else { return }
            self.controls?.zoomPercent = nil
            self.syncTextControls()
        }
        setAccessibilityLabel(newURL.lastPathComponent)
        spinner.startAnimation(nil)
        loadTask = Task { [weak self] in
            let edge = ImagePipeline.previewEdge
            let raster = await ImagePipeline.shared.image(newURL, edge: edge)
            guard !Task.isCancelled, let self, self.url == newURL else { return }
            self.spinner.stopAnimation(nil)
            guard let raster, let first = raster.image else {
                self.message.stringValue = "无法读取图片"
                return
            }
            self.bitmap = first
            self.original = raster.pixels
            self.scalable = raster.scalable
            self.animated = raster.isAnimatedGIF
            self.displayedEdge = edge
            self.refresh()
            self.syncTextControls()
            if self.animated { self.animateGIF(newURL, edge: edge) }
        }
    }

    func close() {
        stopTextRecognition()
        setMotionPlayer(nil)
        loadTask?.cancel()
        animation = nil
        detailTask?.cancel()
        url = nil
        bitmap = nil
        original = .zero
        scalable = false
        animated = false
        dragStart = nil
        lastPublished = nil
        displayedEdge = 0
        pendingEdge = nil
        spinner.stopAnimation(nil)
        needsDisplay = true
        syncTextControls()
    }

    func setMotionPlayer(_ player: AVPlayer?) {
        if motionLayer?.player === player { return }
        motionObservation?.invalidate()
        motionObservation = nil
        motionLayer?.player = nil
        motionLayer?.removeFromSuperlayer()
        motionLayer = nil
        guard let player else { syncTextControls(); return }
        stopTextRecognition()

        wantsLayer = true
        layer?.masksToBounds = true
        let surface = AVPlayerLayer(player: player)
        surface.opacity = 0
        surface.videoGravity = .resizeAspectFill
        surface.masksToBounds = true
        layer?.addSublayer(surface)
        motionLayer = surface
        syncTextControls()
        updateMotionGeometry()
        motionObservation = surface.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] surface, _ in
            DispatchQueue.main.async { [weak self, weak surface] in
                guard let self, let surface, self.motionLayer === surface else { return }
                // Leave the still visible during decoder startup. Blend in the first video frame.
                CATransaction.begin()
                CATransaction.setAnimationDuration(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.12)
                surface.opacity = surface.isReadyForDisplay ? 1 : 0
                CATransaction.commit()
            }
        }
    }

    private func updateMotionGeometry() {
        guard let motionLayer else { return }
        let factor = scale / backing
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        motionLayer.bounds = CGRect(x: 0, y: 0, width: original.width * factor, height: original.height * factor)
        motionLayer.position = CGPoint(x: center.x + pan.x, y: center.y + pan.y)
        motionLayer.setAffineTransform(CGAffineTransform(rotationAngle: -CGFloat(turns) * .pi / 2))
        CATransaction.commit()
    }

    private func animateGIF(_ file: URL, edge: Int) {
        animation = GIFPlayback(frames: GIFFrames(url: file, edge: edge)) { [weak self] image in
            self?.bitmap = image
            self?.needsDisplay = true
        }
        updateAnimationVisibility()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification] {
            center.removeObserver(self, name: name, object: nil)
            if let window {
                center.addObserver(self, selector: #selector(windowVisibilityChanged(_:)), name: name, object: window)
            }
        }
        updateAnimationVisibility()
    }

    @objc private func windowVisibilityChanged(_ notification: Notification) {
        updateAnimationVisibility()
    }

    private func updateAnimationVisibility() {
        guard let animation else { return }
        guard let window else { animation.setVisible(false); return }
        animation.setVisible(!window.isMiniaturized && window.occlusionState.contains(.visible))
    }

    private var backing: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1 }
    private var rotated: CGSize {
        turns.isMultiple(of: 2) ? original : CGSize(width: original.height, height: original.width)
    }
    private var scale: CGFloat {
        guard fitted, rotated.width > 0, rotated.height > 0 else { return fixedScale }
        let x = bounds.width * backing / rotated.width
        let y = bounds.height * backing / rotated.height
        return max(0.000001, min(scalable ? 1_000_000 : 1, x, y))
    }
    private var center: CGPoint { CGPoint(x: bounds.midX, y: bounds.midY) }

    func fit() {
        fitted = true
        pan = .zero
        refresh()
    }

    func rotate() {
        stopTextRecognition()
        turns = (turns + 1) % 4
        pan = .zero
        refresh()
    }

    func zoom(by factor: CGFloat, around anchor: CGPoint? = nil) { zoom(to: scale * factor, around: anchor) }

    func zoom(to target: CGFloat, around anchor: CGPoint? = nil) {
        guard bitmap != nil else { return }
        let old = scale
        let p = anchor ?? center
        let fitScale = min(bounds.width * backing / rotated.width, bounds.height * backing / rotated.height)
        let ceiling = scalable ? max(32, min(1_000_000, fitScale * 4)) : 32
        fixedScale = min(ceiling, max(min(0.02, fitScale), target))
        fitted = false
        let ratio = fixedScale / old
        pan.x = (pan.x + center.x - p.x) * ratio + p.x - center.x
        pan.y = (pan.y + center.y - p.y) * ratio + p.y - center.y
        refresh()
    }

    private func refresh() {
        guard bitmap != nil else { return }
        let factor = scale / backing
        let x = max(0, (rotated.width * factor - bounds.width) / 2)
        let y = max(0, (rotated.height * factor - bounds.height) / 2)
        pan.x = min(x, max(-x, pan.x))
        pan.y = min(y, max(-y, pan.y))
        needsDisplay = true
        updateMotionGeometry()
        updateTextGeometry()
        let percent = Int((scale * 100).rounded())
        if lastPublished != percent {
            lastPublished = percent
            // layout() can run inside a SwiftUI update transaction.
            DispatchQueue.main.async { [weak self] in
                guard let self, self.lastPublished == percent, self.controls?.canvas === self else { return }
                if self.controls?.zoomPercent != percent { self.controls?.zoomPercent = percent }
            }
        }
        requestDetail()
    }

    private func requestDetail() {
        guard !animated, let url else { return }
        let sourceEdge = max(original.width, original.height)
        let decodeCap = RasterDecoder.decodeEdge(for: original, requested: RasterDecoder.largestDisplayEdge, scalable: scalable)
        let desired = min(CGFloat(decodeCap), sourceEdge * scale)
        let target = desired > CGFloat(displayedEdge)
            ? ImagePipeline.detailEdges.first { CGFloat($0) >= desired } : nil
        guard pendingEdge != target else { return }
        detailTask?.cancel()
        pendingEdge = target
        guard let edge = target else { detailTask = nil; return }
        // At native resolution no further zoom can require a higher tier.
        let delay: Duration = desired >= CGFloat(decodeCap) ? .milliseconds(40) : .milliseconds(100)
        detailTask = Task { [weak self] in
            var raster = await ImagePipeline.shared.cachedDetail(url, edge: edge)
            if raster == nil {
                do { try await Task.sleep(for: delay) } catch { return }
                raster = await ImagePipeline.shared.image(url, edge: edge)
            }
            guard !Task.isCancelled, let self, self.url == url, self.pendingEdge == edge else { return }
            self.pendingEdge = nil
            self.detailTask = nil
            guard let higher = raster?.image else { return }
            self.displayedEdge = max(edge, higher.width, higher.height)
            self.bitmap = higher
            self.needsDisplay = true
        }
    }

    private func syncTextControls() {
        // NSViewRepresentable can update during a SwiftUI render transaction.
        DispatchQueue.main.async { [weak self] in
            guard let self, let controls = self.controls, controls.canvas === self else { return }
            let available = self.canRecognizeText
            let active = self.textRecognition?.active == true
            if controls.canRecognizeText != available { controls.canRecognizeText = available }
            if controls.textRecognitionActive != active { controls.textRecognitionActive = active }
        }
    }

    fileprivate func toggleTextRecognition() {
        if stopTextRecognition() { return }
        guard canRecognizeText, let url, let bitmap else { return }
        let recognition = CanvasTextRecognition()
        textRecognition = recognition
        updateTextGeometry()
        let orientation: CGImagePropertyOrientation = [.up, .right, .down, .left][turns]
        message.stringValue = ""
        recognition.start(url, preview: bitmap, orientation: orientation, in: self) { [weak self, weak recognition] result in
            guard let self, self.textRecognition === recognition else { return }
            self.message.stringValue = result ?? ""
            self.syncTextControls()
        }
        syncTextControls()
    }

    @discardableResult
    fileprivate func stopTextRecognition() -> Bool {
        guard let textRecognition else { return false }
        textRecognition.stop()
        self.textRecognition = nil
        message.stringValue = ""
        syncTextControls()
        return true
    }

    private func updateTextGeometry() {
        guard let textRecognition else { return }
        let factor = scale / backing
        let size = CGSize(width: rotated.width * factor, height: rotated.height * factor)
        textRecognition.imageRect = CGRect(x: center.x + pan.x - size.width / 2,
                                           y: center.y + pan.y - size.height / 2,
                                           width: size.width, height: size.height)
    }

    override func layout() { super.layout(); refresh() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); refresh() }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let bitmap, let context = NSGraphicsContext.current?.cgContext else { return }
        let factor = scale / backing
        let size = CGSize(width: original.width * factor, height: original.height * factor)
        context.saveGState()
        context.translateBy(x: center.x + pan.x, y: center.y + pan.y)
        context.rotate(by: -CGFloat(turns) * .pi / 2)
        context.interpolationQuality = .high
        context.draw(bitmap, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
        context.restoreGState()
    }

    override func magnify(with event: NSEvent) {
        zoom(by: max(0.1, 1 + event.magnification), around: convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.012 : 0.15)
        zoom(by: exp(min(1, max(-1, delta))), around: convert(event.locationInWindow, from: nil))
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2 {
            if fitted { zoom(to: 1, around: point) } else { fit() }
        }
        dragStart = point
    }

    override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let previous = dragStart else { return }
        pan.x += point.x - previous.x
        pan.y += point.y - previous.y
        dragStart = point
        refresh()
    }

    override func mouseUp(with event: NSEvent) { dragStart = nil }
}
