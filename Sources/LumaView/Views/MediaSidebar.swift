import AppKit
import SwiftUI
import FolderCore

@MainActor
struct FloatingMediaSidebar: View {
    @ObservedObject var model: BrowserModel
    @ObservedObject var edge: ChromeEdge
    @AppStorage("mediaSidebarWidth") private var savedWidth = 148.0
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        let width = clamped(savedWidth + drag)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        EdgeHotZone(state: edge)
            .frame(width: edge.visible ? width + 10 : 16)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .trailing) {
                if edge.visible {
                    HStack(spacing: 0) {
                        MediaSidebar(model: model)
                        SidebarDivider(name: "媒体栏宽度", width: width, floating: true) { delta in
                            savedWidth = clamped(width + delta)
                        }
                        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .updating($drag) { value, state, _ in state = value.translation.width }
                            .onEnded { value in savedWidth = clamped(savedWidth + value.translation.width) })
                    }
                    .frame(width: width)
                    .clipShape(shape)
                    .glassEffect(.regular, in: shape)
                }
            }
            .padding(.top, 50)
            .padding(.bottom, 60)
            .onDisappear { edge.reset() }
    }

    private func clamped(_ width: CGFloat) -> CGFloat { min(280, max(106, width)) }
}

@MainActor
private struct MediaSidebar: View {
    @ObservedObject var model: BrowserModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 10) {
                    ForEach(model.files) { item in
                        let selected = model.selected?.url == item.url
                        Button {
                            if let position = model.files.firstIndex(of: item) { model.select(position) }
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                MediaThumbnail(url: item.url, isVideo: item.isVideo)
                                    .id(model.revision)
                                    .frame(height: 77)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .accessibilityHidden(true)
                                Text(verbatim: item.url.lastPathComponent)
                                    .font(.caption)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .padding(5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(selected ? Color.accentColor.opacity(0.16) : .clear,
                                        in: RoundedRectangle(cornerRadius: 9))
                            .overlay {
                                if selected {
                                    RoundedRectangle(cornerRadius: 9)
                                        .strokeBorder(Color.accentColor, lineWidth: 1.5)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(item.url.lastPathComponent)
                        .accessibilityLabel(item.url.lastPathComponent)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .id(item.url)
                    }
                }
                .padding(9)
                .background(alignment: .topLeading) {
                    MediaSidebarScrollerStyle().frame(width: 0, height: 0)
                }
            }
            .onChange(of: model.selected?.url, initial: true) { _, url in
                if let url { proxy.scrollTo(url) }
            }
        }
        .accessibilityLabel("媒体缩略图")
    }
}

private struct MediaSidebarScrollerStyle: NSViewRepresentable {
    final class StyleView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyStyle()
        }

        func applyStyle() {
            guard window != nil, let scrollView = enclosingScrollView else { return }
            if scrollView.scrollerKnobStyle != .light { scrollView.scrollerKnobStyle = .light }
            // The knob style applies to overlay scrollers. Always-visible scrollers use appearance.
            if let scroller = scrollView.verticalScroller, scroller.appearance?.name != .darkAqua {
                scroller.appearance = NSAppearance(named: .darkAqua)
            }
        }
    }

    func makeNSView(context: Context) -> StyleView { StyleView() }
    func updateNSView(_ view: StyleView, context: Context) { view.applyStyle() }
}
