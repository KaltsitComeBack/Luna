import SwiftUI
import FolderCore

@MainActor
struct MediaSidebar: View {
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
            }
            .onChange(of: model.selected?.url, initial: true) { _, url in
                if let url { proxy.scrollTo(url) }
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .accessibilityLabel("媒体缩略图")
    }
}
