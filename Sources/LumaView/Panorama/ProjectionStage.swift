import AppKit
import FolderCore
import SwiftUI

@MainActor
struct ProjectionStage: View {
    let item: MediaFile
    let controls: ImageControls
    let projectionChanged: (URL, Bool) -> Void
    @State private var automaticURL: URL?
    @State private var manual: (url: URL, spherical: Bool)?
    @State private var reset = 0
    @State private var failed = false

    private var spherical: Bool {
        if let manual, manual.url == item.url { return manual.spherical }
        return automaticURL == item.url
    }

    var body: some View {
        Group {
            if item.isVideo {
                NativeVideoView(url: item.url, spherical: spherical, resetView: reset, onPanoramaFailure: fallback)
            } else if spherical {
                PanoramaSurface(photo: item.url, reset: reset, onFailure: fallback).id(item.url)
            } else {
                ImageCanvas(url: item.url, controls: controls)
            }
        }
        .overlay(alignment: .topTrailing) {
            Menu {
                Button(spherical ? "切换到平面" : "以 360° 全景浏览") { manual = (item.url, !spherical) }
                if spherical {
                    Button("重置全景视角") { reset &+= 1 }
                }
            } label: {
                Image(systemName: spherical ? "globe" : "viewfinder")
                    .frame(width: 30, height: 28)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(spherical ? "360° 全景视图" : "切换全景视图")
            .accessibilityLabel("全景视图")
            .padding(12)
        }
        .onChange(of: item.url) { _, _ in
            manual = nil
            automaticURL = nil
        }
        .onChange(of: spherical, initial: true) { _, enabled in projectionChanged(item.url, enabled) }
        .task(id: item.url) {
            let url = item.url
            let result = await PanoramaMetadata.detect(url, video: item.isVideo)
            if !Task.isCancelled, result { automaticURL = url }
        }
        .alert("无法显示全景画面", isPresented: $failed) {
            Button("好") {}
        } message: {
            Text("已切换到平面视图。")
        }
    }

    private func fallback() {
        manual = (item.url, false)
        failed = true
    }
}
