import AppKit
import SwiftUI

@MainActor
final class ChromeEdge: ObservableObject {
    @Published private(set) var visible = false
    private var inside = false
    private var editing = false
    private var timer: Timer?
    weak var region: NSView?

    func move(at windowPoint: CGPoint, allowReveal: Bool = true) {
        guard let region, region.window != nil else { return }
        let location = region.convert(windowPoint, from: nil)
        if region.bounds.contains(location) {
            if allowReveal && (!inside || !visible) { entered() }
        } else if inside {
            exited()
        }
    }

    func entered() {
        inside = true
        guard NSEvent.pressedMouseButtons == 0 else { return }
        timer?.invalidate()
        timer = nil
        if !visible { visible = true }
    }

    func exited() {
        inside = false
        schedule(.milliseconds(650))
    }

    func reveal() {
        if !visible { visible = true }
        schedule(.seconds(3))
    }

    func toggle() {
        if visible { reset() } else { reveal() }
    }

    func setEditing(_ value: Bool) {
        editing = value
        if value { timer?.invalidate(); timer = nil }
        else if !inside { schedule(.milliseconds(650)) }
    }

    func releasedMouse() {
        if !inside && visible { schedule(.milliseconds(650)) }
    }

    func reset() {
        inside = false
        editing = false
        timer?.invalidate()
        timer = nil
        if visible { visible = false }
    }

    private func schedule(_ delay: Duration) {
        timer?.invalidate()
        timer = nil
        guard visible, !inside, !editing else { return }
        let parts = delay.components
        let interval = Double(parts.seconds) + Double(parts.attoseconds) / 1e18
        // The default run-loop mode also defers hiding during native menu tracking.
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.timer = nil
                if !self.inside, !self.editing, NSEvent.pressedMouseButtons == 0 {
                    self.visible = false
                }
            }
        }
    }
}

@MainActor
final class WindowChrome: ObservableObject {
    let top = ChromeEdge()
    let bottom = ChromeEdge()
    let left = ChromeEdge()
    @Published var fullScreen = false
    var video: VideoSession?
    var dragging = false

    func move(at point: CGPoint) {
        top.move(at: point)
        bottom.move(at: point)
        left.move(at: point)
    }

    func releaseMouse(at point: CGPoint?) {
        if let point {
            top.move(at: point, allowReveal: !dragging)
            bottom.move(at: point, allowReveal: !dragging)
            left.move(at: point, allowReveal: !dragging)
        }
        dragging = false
        top.releasedMouse()
        bottom.releasedMouse()
        left.releasedMouse()
    }

    func resignKey() {
        dragging = false
        top.reset()
        bottom.reset()
        left.reset()
    }
}

struct EdgeHotZone: NSViewRepresentable {
    let state: ChromeEdge

    final class TrackingView: NSView {
        weak var state: ChromeEdge?
        private var area: NSTrackingArea?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func updateTrackingAreas() {
            if let area { removeTrackingArea(area) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited,
                .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
            addTrackingArea(area)
            self.area = area
            super.updateTrackingAreas()
        }

        override func mouseEntered(with event: NSEvent) { state?.entered() }
        override func mouseExited(with event: NSEvent) { state?.exited() }
    }

    func makeNSView(context: Context) -> TrackingView { TrackingView() }
    func updateNSView(_ view: TrackingView, context: Context) {
        view.state = state
        state.region = view
    }
}

struct WindowDragRegion: NSViewRepresentable {
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            guard let window else { return }
            if event.clickCount == 2 {
                window.performZoom(nil)
            } else {
                window.performDrag(with: event)
            }
        }
    }
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ view: DragView, context: Context) {}
}

struct HoverBar<Content: View>: View {
    @ObservedObject var state: ChromeEdge
    let alignment: Alignment
    var height: CGFloat = 70
    @ViewBuilder var content: () -> Content

    var body: some View {
        EdgeHotZone(state: state)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay(alignment: alignment) {
                if state.visible {
                    content()
                }
            }
    }
}

extension View {
    func chromeGlass() -> some View {
        glassEffect(.regular, in: .capsule)
    }
}
