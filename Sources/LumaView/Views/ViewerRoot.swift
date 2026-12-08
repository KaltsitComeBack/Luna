import AppKit
import FolderCore
import SwiftUI

@MainActor
struct ViewerRoot: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject private var livePhoto: LivePhotoSession
    @StateObject private var inspector = MediaInspectorModel()
    @State private var targeted = false
    @State private var hovering = false
    @State private var panoramaURL: URL?

    private struct Selection: Hashable {
        let url: URL?
        let revision: Int
        let still: URL?
        let inspectHDR: Bool
    }

    init(model: BrowserModel) {
        self.model = model
        livePhoto = model.livePhoto
    }

    var body: some View {
        VStack(spacing: 0) {
            HSplitView {
                VStack(spacing: 0) {
                    stage
                    if !model.files.isEmpty {
                        Divider()
                        Filmstrip(model: model)
                    }
                }
                .frame(minWidth: 450, maxWidth: .infinity, maxHeight: .infinity)
                .layoutPriority(1)
                if model.showingInfo {
                    InspectorPanel(model: inspector)
                        .frame(minWidth: 235, idealWidth: 300, maxWidth: 440, maxHeight: .infinity)
                }
            }
            Divider()
            StatusBar(model: model, images: model.images, inspector: inspector,
                      panorama: panoramaURL != nil && panoramaURL == model.selected?.url)
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: \.isFileURL) else { return false }
            model.open(url)
            return true
        } isTargeted: { targeted = $0 }
        .overlay {
            if targeted {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 3)
                    .allowsHitTesting(false)
            }
        }
        .task(id: Selection(url: model.selected?.url, revision: model.revision, still: livePhoto.contents?.still,
                            inspectHDR: model.showingInfo && model.selected?.isVideo == true)) {
            await inspector.load(model.selected, contents: livePhoto.contents, inspectHDR: model.showingInfo)
        }
        .alert("无法完成操作", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("好") { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }

    private var stage: some View {
        ZStack {
            Color(nsColor: .underPageBackgroundColor)
            if let selected = model.selected {
                if selected.isLivePhoto {
                    LivePhotoView(url: selected.url, controls: model.images, session: livePhoto)
                } else {
                    ProjectionStage(item: selected, controls: model.images) { url, enabled in
                        if model.selected?.url == url { panoramaURL = enabled ? url : nil }
                    }
                    .id(model.revision)
                }
                HStack {
                    arrow(back: true)
                    Spacer()
                    arrow(back: false)
                }
                .padding(.horizontal, 14)
                .opacity(hovering ? 1 : 0)
                .allowsHitTesting(hovering)
            } else if model.loading {
                ProgressView("正在读取文件夹…")
            } else {
                VStack(spacing: 16) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 47, weight: .light))
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                    Text(model.folder == nil ? "打开图片或视频" : "此文件夹中没有可浏览的媒体")
                        .font(.title2.weight(.medium))
                    if model.folder == nil {
                        Text("将文件或文件夹拖到此处").foregroundStyle(.secondary)
                    }
                    Button("选择文件或文件夹…") { model.openPanel() }
                        .controlSize(.large)
                }
                .padding()
            }
        }
        .onHover { hovering = $0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private func arrow(back: Bool) -> some View {
        Button {
            model.select(model.index + (back ? -1 : 1))
        } label: {
            Image(systemName: back ? "chevron.left" : "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 34, height: 34)
                .background(.regularMaterial, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(back ? "上一个（←）" : "下一个（→）")
        .accessibilityLabel(back ? "上一个文件" : "下一个文件")
        .opacity((back ? model.previousAvailable : model.nextAvailable) ? 1 : 0)
        .disabled(!(back ? model.previousAvailable : model.nextAvailable))
    }
}
