import AppKit
import SwiftUI

@MainActor
struct StatusBar: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var images: ImageControls
    @ObservedObject var inspector: MediaInspectorModel
    let panorama: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: model.selected?.isVideo == true ? "film" : "photo")
                .accessibilityHidden(true)
            Text(model.files.isEmpty ? "0 个文件" : "\(model.index + 1) / \(model.files.count)")
                .monospacedDigit()
            if inspector.report?.path == model.selected?.url.path {
                if let resolution = inspector.resolutionText {
                    Divider().frame(height: 12)
                    Text(verbatim: resolution).monospacedDigit()
                }
                if let size = inspector.fileSizeText { Text(verbatim: size) }
            }
            if model.loading { ProgressView().controlSize(.mini).help("正在读取文件夹") }
            Spacer()
            if model.selected?.isVideo == false, !panorama {
                Button { images.zoomOut() } label: { Image(systemName: "minus.magnifyingglass") }
                    .help("缩小").accessibilityLabel("缩小")
                Menu {
                    Button("适应窗口") { images.fit() }
                    Button("实际像素（100%）") { images.actualSize() }
                } label: {
                    Text(verbatim: images.zoomPercent.map { "\($0)%" } ?? "—").monospacedDigit()
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .accessibilityLabel("缩放比例")
                Button { images.zoomIn() } label: { Image(systemName: "plus.magnifyingglass") }
                    .help("放大").accessibilityLabel("放大")
                Divider().frame(height: 12)
            }
            Button { NSApp.keyWindow?.toggleFullScreen(nil) } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }
            .help("切换全屏（⌃⌘F）").accessibilityLabel("切换全屏")
        }
        .buttonStyle(.borderless)
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 15)
        .frame(height: 32)
        .background(.bar)
    }
}
