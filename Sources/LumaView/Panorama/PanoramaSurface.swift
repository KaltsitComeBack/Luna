import AppKit
import AVFoundation
import CoreVideo
import MetalKit
import SwiftUI

@MainActor
struct PanoramaSurface: NSViewRepresentable {
    var photo: URL?
    var item: AVPlayerItem?
    var playing = false
    var frameRevision: UInt64 = 0
    let reset: Int
    let onFailure: () -> Void

    func makeNSView(context: Context) -> PanoramaCanvas {
        PanoramaCanvas(frame: .zero, device: PanoramaRenderer.device)
    }

    func updateNSView(_ view: PanoramaCanvas, context: Context) {
        view.onFailure = onFailure
        view.configure(photo: photo, item: item)
        view.update(playing: playing, frameRevision: frameRevision, reset: reset)
    }

    static func dismantleNSView(_ view: PanoramaCanvas, coordinator: ()) { view.close() }
}

@MainActor
final class PanoramaCanvas: MTKView {
    var onFailure: (() -> Void)?
    private var renderer: PanoramaRenderer?
    private var photo: URL?
    private weak var item: AVPlayerItem?
    private var output: AVPlayerItemVideoOutput?
    private var outputAttached = false
    private var load: Task<Void, Never>?
    private var camera = PanoramaCamera()
    private var dragPoint: CGPoint?
    private var clock: CADisplayLink?
    private var windowObserver: NSObjectProtocol?
    private var playing = false
    private var frameRevision: UInt64 = 0
    private var reset = 0
    private var dirty = true
    private var drawnSize = CGSize.zero
    private var firstFrameDeadline: CFTimeInterval?
    private var refreshDeadline: CFTimeInterval?
    private var frontFrame: PanoramaFrame?
    private var photoTexture: MTLTexture?

    override init(frame frameRect: CGRect, device: (any MTLDevice)?) {
        super.init(frame: frameRect, device: device)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("360° 全景画面")
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColorMake(0, 0, 0, 1)
        isPaused = true
        enableSetNeedsDisplay = true
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
    }

    required init(coder: NSCoder) { fatalError("PanoramaCanvas must be created in code") }

    func configure(photo: URL?, item: AVPlayerItem?) {
        guard self.photo != photo || self.item !== item else { return }
        releaseMedia()
        self.photo = photo
        self.item = item
        guard self.renderer != nil || device != nil else { reportFailure(); return }
        load = Task { [weak self] in
            guard let renderer = await PanoramaRenderer.shared(), !Task.isCancelled, let self else {
                if !Task.isCancelled { self?.reportFailure() }
                return
            }
            self.renderer = renderer
            if let photo {
                let task = Task.detached(priority: .userInitiated) {
                    guard !Task.isCancelled,
                          let image = RasterDecoder.still(photo, edge: RasterDecoder.largestDisplayEdge)?.image else { return nil as MTLTexture? }
                    return try? MTKTextureLoader(device: renderer.device).newTexture(cgImage: image, options: [.SRGB: false])
                }
                let texture = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
                guard !Task.isCancelled else { return }
                guard let texture else { self.reportFailure(); return }
                self.photoTexture = texture
                self.invalidateView()
            } else if let item {
                let track = try? await item.asset.loadTracks(withMediaType: .video).first
                let format = try? await track?.load(.formatDescriptions).first
                guard !Task.isCancelled else { return }
                let is709 = format.map(Self.is709) == true
                self.configureOutput(use709: is709)
            }
        }
    }

    private static func is709(_ format: CMFormatDescription) -> Bool {
        let ext = CMFormatDescriptionGetExtensions(format) as? [String: Any] ?? [:]
        return ext[kCMFormatDescriptionExtension_ColorPrimaries as String] as? String == kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String &&
            ext[kCMFormatDescriptionExtension_TransferFunction as String] as? String == kCMFormatDescriptionTransferFunction_ITU_R_709_2 as String &&
            ext[kCMFormatDescriptionExtension_YCbCrMatrix as String] as? String == kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2 as String
    }

    private func configureOutput(use709: Bool) {
        let pixelFormat = use709 ? kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange : kCVPixelFormatType_32BGRA
        let output = AVPlayerItemVideoOutput(outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Int](),
            AVVideoAllowWideColorKey: false
        ])
        output.suppressesPlayerRendering = true
        self.output = output
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: use709 ? CGColorSpace.itur_709 : CGColorSpace.sRGB)
        visibilityChanged()
    }

    private func setOutputAttached(_ attached: Bool) {
        guard attached != outputAttached, let output, let item else { return }
        if attached {
            item.add(output)
        } else {
            item.remove(output)
            frontFrame = nil
            renderer?.flushTextures()
        }
        outputAttached = attached
    }

    func update(playing: Bool, frameRevision: UInt64, reset: Int) {
        let resumed = !self.playing && playing
        self.playing = playing
        if reset != self.reset {
            self.reset = reset
            camera = PanoramaCamera()
            invalidateView()
        }
        if frameRevision != self.frameRevision || resumed {
            self.frameRevision = frameRevision
            refreshFrame()
        }
        updateClock()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let windowObserver { NotificationCenter.default.removeObserver(windowObserver) }
        windowObserver = nil
        if let window {
            windowObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.visibilityChanged() }
            }
        }
        visibilityChanged()
    }

    private var visible: Bool {
        guard let window else { return false }
        return !window.isMiniaturized && window.occlusionState.contains(.visible)
    }

    private func visibilityChanged() {
        if visible {
            setOutputAttached(true)
            refreshFrame()
            invalidateView()
        } else {
            firstFrameDeadline = nil
            refreshDeadline = nil
            stopClock()
            setOutputAttached(false)
        }
    }

    private func refreshFrame() {
        guard outputAttached, visible else { return }
        let now = CACurrentMediaTime()
        refreshDeadline = now + 0.35
        if frontFrame == nil { firstFrameDeadline = now + 5 }
        updateClock()
    }

    private func updateClock() {
        let needsClock = visible && outputAttached &&
            (playing || refreshDeadline != nil || firstFrameDeadline != nil)
        guard needsClock else { stopClock(); return }
        guard clock == nil else { return }
        let link = displayLink(target: self, selector: #selector(tick(_:)))
        link.add(to: .main, forMode: .common)
        clock = link
    }

    private func stopClock() {
        clock?.invalidate()
        clock = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let output, visible else { stopClock(); return }
        let time = output.itemTime(forHostTime: link.targetTimestamp)
        if time.isNumeric, output.hasNewPixelBuffer(forItemTime: time),
           let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil),
           let renderer, let frame = renderer.frame(buffer) {
            frontFrame = frame
            firstFrameDeadline = nil
            refreshDeadline = nil
            dirty = true
        }
        if let firstFrameDeadline, link.timestamp > firstFrameDeadline {
            releaseMedia()
            reportFailure()
        }
        if let refreshDeadline, link.timestamp > refreshDeadline { self.refreshDeadline = nil }
        if dirty { needsDisplay = true }
        updateClock()
    }

    private func reportFailure() {
        DispatchQueue.main.async { [weak self] in self?.onFailure?() }
    }

    private func invalidateView() {
        dirty = true
        if visible, clock == nil { needsDisplay = true }
    }

    override func draw(_ dirtyRect: NSRect) {
        let size = drawableSize
        // SwiftUI can invalidate an unchanged Metal surface when it updates the surrounding controls.
        guard visible, let renderer, dirty || size != drawnSize else { return }
        dirty = !renderer.draw(in: self, camera: camera, photo: photoTexture, frame: frontFrame)
        if !dirty { drawnSize = size }
        if dirty, clock == nil {
            // A paused view normally needs one draw. Retry only when both slots were busy.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { [weak self] in
                if self?.dirty == true { self?.invalidateView() }
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        dragPoint = event.locationInWindow
        if event.clickCount == 2 { window?.toggleFullScreen(nil) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let previous = dragPoint else { return }
        let point = event.locationInWindow
        camera.pan(dx: point.x - previous.x, dy: previous.y - point.y, height: bounds.height,
                   reverseDrag: item != nil)
        dragPoint = point
        invalidateView()
    }

    override func mouseUp(with event: NSEvent) { dragPoint = nil }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.008 : 0.12)
        camera.zoom(by: exp(-min(1, max(-1, delta))))
        invalidateView()
    }

    override func magnify(with event: NSEvent) {
        camera.zoom(by: 1 / max(0.1, 1 + event.magnification))
        invalidateView()
    }

    private func releaseMedia() {
        stopClock()
        load?.cancel()
        load = nil
        setOutputAttached(false)
        outputAttached = false
        output = nil
        firstFrameDeadline = nil
        refreshDeadline = nil
        frontFrame = nil
        photoTexture = nil
    }

    func close() {
        releaseMedia()
        photo = nil
        item = nil
        renderer = nil
        if let windowObserver { NotificationCenter.default.removeObserver(windowObserver) }
        windowObserver = nil
        onFailure = nil
    }
}
