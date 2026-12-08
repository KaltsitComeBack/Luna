import AppKit
import FolderCore
import SwiftUI

@MainActor
final class PanoramaMode: ObservableObject {
    @Published private var automaticURL: URL?
    @Published private var manual: (url: URL, spherical: Bool)?
    @Published var reset = 0

    func isSpherical(_ url: URL) -> Bool {
        if let manual, manual.url == url { return manual.spherical }
        return automaticURL == url
    }

    func select(_ url: URL) {
        if automaticURL != nil, automaticURL != url { automaticURL = nil }
        if let manual, manual.url != url { self.manual = nil }
    }

    func setDetected(_ detected: Bool, for url: URL) { automaticURL = detected ? url : nil }
    func setSpherical(_ enabled: Bool, for url: URL) { manual = (url, enabled) }
}

@MainActor
struct ProjectionStage: View {
    let item: MediaFile
    let controls: ImageControls
    @ObservedObject var projection: PanoramaMode
    let chrome: WindowChrome
    @State private var failed = false

    var body: some View {
        Group {
            let spherical = projection.isSpherical(item.url)
            if item.isVideo {
                NativeVideoView(url: item.url, spherical: spherical, resetView: projection.reset,
                                onPanoramaFailure: fallback, chrome: chrome)
            } else if spherical {
                PanoramaSurface(photo: item.url, reset: projection.reset, onFailure: fallback).id(item.url)
            } else {
                ImageCanvas(url: item.url, controls: controls)
                    .overlay(alignment: .bottom) {
                        HoverBar(state: chrome.bottom, alignment: .bottom, height: 64) {
                            ImageZoomBar(controls: controls)
                                .padding(.bottom, 13)
                        }
                    }
            }
        }
        .task(id: item.url) {
            let url = item.url
            projection.select(url)
            let result = await PanoramaMetadata.detect(url, video: item.isVideo)
            if !Task.isCancelled { projection.setDetected(result, for: url) }
        }
        .alert("无法显示全景画面", isPresented: $failed) {
            Button("好") {}
        } message: {
            Text("已切换到平面视图。")
        }
    }

    private func fallback() {
        projection.setSpherical(false, for: item.url)
        failed = true
    }
}

private struct ImageZoomBar: View {
    @ObservedObject var controls: ImageControls

    var body: some View {
        HStack(spacing: 12) {
            Button { controls.zoomOut() } label: { Image(systemName: "minus.magnifyingglass") }
                .accessibilityLabel("缩小")
            Menu {
                Button("适应窗口") { controls.fit() }
                Button("实际像素（100%）") { controls.actualSize() }
            } label: {
                Text(verbatim: controls.zoomPercent.map { "\($0)%" } ?? "—")
                    .monospacedDigit()
            }
            .accessibilityLabel("缩放比例")
            .fixedSize()
            .menuStyle(.borderlessButton)
            Button { controls.zoomIn() } label: { Image(systemName: "plus.magnifyingglass") }
                .accessibilityLabel("放大")
        }
        .buttonStyle(.borderless)
        .font(.callout)
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .chromeGlass()
    }
}
