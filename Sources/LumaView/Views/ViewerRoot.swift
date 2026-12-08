import AppKit
import FolderCore
import SwiftUI

@MainActor
struct ViewerRoot: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var chrome: WindowChrome
    @ObservedObject private var livePhoto: LivePhotoSession
    @StateObject private var inspector = MediaInspectorModel()
    @StateObject private var projection = PanoramaMode()
    @State private var targeted = false
    @AppStorage("mediaSidebarWidth") private var sidebarWidth = 148.0
    @AppStorage("detailSidebarWidth") private var detailsWidth = 282.0
    @GestureState private var leftDrag: CGFloat = 0
    @GestureState private var rightDrag: CGFloat = 0

    private struct Selection: Hashable {
        let url: URL?
        let revision: Int
        let still: URL?
        let visible: Bool
    }

    init(model: BrowserModel, chrome: WindowChrome) {
        self.model = model
        self.chrome = chrome
        livePhoto = model.livePhoto
    }

    var body: some View {
        GeometryReader { geometry in
            let left = model.showingBrowser && model.selected != nil
            let right = model.showingInfo
            let detailsMax = min(390, max(235, geometry.size.width - (left ? 546 : 406)))
            let details = bounded(detailsWidth - rightDrag, minimum: 235, maximum: detailsMax)
            let sidebarMax = min(280, max(106, geometry.size.width - (right ? details + 412 : 406)))
            let sidebar = bounded(sidebarWidth + leftDrag, minimum: 106, maximum: sidebarMax)
            HStack(spacing: 0) {
                if left {
                    MediaSidebar(model: model)
                        .padding(.top, 48)
                        .frame(width: sidebar)
                        .frame(maxHeight: .infinity)
                        .background(Color(nsColor: .controlBackgroundColor))
                    SidebarDivider(name: "媒体栏宽度", width: sidebar) { delta in
                        sidebarWidth = bounded(sidebar + delta, minimum: 106, maximum: sidebarMax)
                    }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .updating($leftDrag) { value, state, _ in state = value.translation.width }
                        .onEnded { value in
                            sidebarWidth = bounded(sidebarWidth + value.translation.width, minimum: 106, maximum: sidebarMax)
                        })
                }
                stage.frame(maxWidth: .infinity, maxHeight: .infinity)
                if right {
                    SidebarDivider(name: "详细信息栏宽度", width: details) { delta in
                        detailsWidth = bounded(details + delta, minimum: 235, maximum: detailsMax)
                    }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .updating($rightDrag) { value, state, _ in state = value.translation.width }
                        .onEnded { value in
                            detailsWidth = bounded(detailsWidth - value.translation.width, minimum: 235, maximum: detailsMax)
                        })
                    InspectorPanel(model: inspector)
                        .padding(.top, 47)
                        .frame(width: details)
                        .frame(maxHeight: .infinity)
                        .background(Color(nsColor: .windowBackgroundColor))
                }
            }
            .overlay(alignment: .top) {
                titleArea
            }
        }
        .ignoresSafeArea()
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
                            visible: model.showingInfo)) {
            await inspector.load(model.showingInfo ? model.selected : nil,
                                 contents: livePhoto.contents, inspectHDR: model.showingInfo)
        }
        .alert("无法完成操作", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("好") { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "") }
    }

    private func bounded(_ width: CGFloat, minimum: CGFloat, maximum: CGFloat) -> CGFloat {
        min(maximum, max(minimum, width))
    }

    private var titleArea: some View {
        ZStack(alignment: .topLeading) {
            if !chrome.fullScreen {
                WindowDragRegion()
                    .frame(height: 32)
                    .padding(.leading, 76)
            }
            HoverBar(state: chrome.top, alignment: .top, height: 53) {
                ViewerActions(model: model, images: model.images, projection: projection)
                    .padding(.top, 8)
            }
        }
    }

    private var stage: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            if let selected = model.selected {
                if selected.isLivePhoto {
                    LivePhotoView(url: selected.url, controls: model.images, session: livePhoto, chrome: chrome.bottom)
                } else {
                    ProjectionStage(item: selected, controls: model.images, projection: projection, chrome: chrome)
                        .id(model.revision)
                }
            } else if model.loading {
                ProgressView("正在读取文件夹…")
            } else {
                ContentUnavailableView {
                    Label(model.folder == nil ? "打开图片或视频" : "没有可浏览的媒体",
                          systemImage: "photo.on.rectangle.angled")
                } description: {
                    if model.folder == nil { Text("也可以拖入文件或文件夹") }
                } actions: {
                    Button("选择文件或文件夹…") { model.openPanel() }
                }
            }
        }
        .clipped()
    }
}

@MainActor
private struct ViewerActions: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var images: ImageControls
    @ObservedObject var projection: PanoramaMode

    var body: some View {
        HStack(spacing: 4) {
            tool("打开文件或文件夹", icon: "folder") { model.openPanel() }
            tool(model.showingBrowser ? "隐藏媒体栏" : "显示媒体栏", icon: "sidebar.left", selected: model.showingBrowser) {
                model.showingBrowser.toggle()
            }
            .disabled(model.selected == nil)
            if let item = model.selected {
                if !item.isVideo, !projection.isSpherical(item.url) {
                    tool("顺时针旋转视图", icon: "rotate.right") { images.rotateClockwise() }
                    tool("识别图中文字", icon: "text.viewfinder", selected: images.textRecognitionActive) {
                        images.recognizeText()
                    }
                    .disabled(!images.canRecognizeText)
                }
                if !item.isLivePhoto {
                    Menu {
                        let spherical = projection.isSpherical(item.url)
                        Button(spherical ? "切换到平面" : "以 360° 全景浏览") {
                            projection.setSpherical(!spherical, for: item.url)
                        }
                        if spherical {
                            Button("重置全景视角") { projection.reset &+= 1 }
                        }
                    } label: {
                        Image(systemName: "globe")
                            .frame(width: 33, height: 30)
                    }
                    .fixedSize()
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .help("全景视图")
                    .accessibilityLabel("全景视图")
                }
            }
            tool(model.showingInfo ? "隐藏详细信息" : "显示详细信息", icon: "sidebar.right", selected: model.showingInfo) {
                model.showingInfo.toggle()
            }
            .disabled(model.selected == nil)
        }
        .padding(3)
        .chromeGlass()
    }

    private func tool(_ label: String, icon: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .frame(width: 33, height: 30)
                .background(selected ? Color.primary.opacity(0.11) : .clear, in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct SidebarDivider: View {
    let name: String
    let width: CGFloat
    let adjust: (CGFloat) -> Void
    @State private var hovering = false

    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(width: 1)
            .frame(width: 6)
            .background(Color(nsColor: .windowBackgroundColor))
            .contentShape(Rectangle())
            .onHover { inside in
                guard inside != hovering else { return }
                hovering = inside
                if inside { NSCursor.resizeLeftRight.push() }
                else { NSCursor.pop() }
            }
            .onDisappear { if hovering { NSCursor.pop() } }
            .accessibilityElement()
            .accessibilityLabel(name)
            .accessibilityValue("\(Int(width.rounded()))")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: adjust(12)
                case .decrement: adjust(-12)
                @unknown default: break
                }
            }
    }
}
