import SwiftUI
import FolderCore

@MainActor
struct Filmstrip: View {
    @ObservedObject var model: BrowserModel

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 9) {
                    ForEach(model.files) { item in
                        let selected = model.selected?.url == item.url
                        Button {
                            if let i = model.files.firstIndex(of: item) { model.select(i) }
                        } label: {
                            MediaThumbnail(url: item.url, isVideo: item.isVideo)
                                .id(model.revision)
                                .frame(width: 78, height: 54)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                                .padding(3)
                                .overlay {
                                    if selected {
                                        RoundedRectangle(cornerRadius: 8)
                                            .strokeBorder(Color.accentColor, lineWidth: 2)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .id(item.url)
                        .help(item.url.lastPathComponent)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
            }
            .frame(height: 82)
            .background(Color(nsColor: .windowBackgroundColor))
            .onChange(of: model.selected?.url, initial: true) { _, url in
                if let url { proxy.scrollTo(url, anchor: .center) }
            }
            .onChange(of: model.files.count) { _, _ in
                if let url = model.selected?.url { proxy.scrollTo(url, anchor: .center) }
            }
        }
    }
}
