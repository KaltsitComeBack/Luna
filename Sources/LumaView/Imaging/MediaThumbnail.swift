import SwiftUI

struct MediaThumbnail: View {
    let url: URL
    let isVideo: Bool
    @State private var raster: MediaRaster?

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottomLeading) {
                Rectangle().fill(Color.secondary.opacity(0.12))
                if let image = raster?.image {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                } else {
                    Image(systemName: isVideo ? "film" : "photo")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if isVideo {
                    HStack(spacing: 3) {
                        Image(systemName: "play.fill").font(.system(size: 8))
                        if let duration = raster?.duration {
                            Text(Self.time(duration)).monospacedDigit()
                        }
                    }
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 2)
                    .background(.black.opacity(0.7), in: Capsule())
                    .padding(4)
                }
            }
        }
        .accessibilityLabel(url.lastPathComponent)
        .task(id: url) {
            raster = nil
            let result = await ImagePipeline.shared.thumbnail(url, video: isVideo)
            if !Task.isCancelled { raster = result }
        }
    }

    private static func time(_ duration: Double) -> String {
        guard duration >= 0, duration < Double(Int.max) else { return "—" }
        let seconds = Int(duration)
        if seconds >= 3600 {
            return String(format: "%lld:%02lld:%02lld", Int64(seconds / 3600), Int64(seconds / 60 % 60), Int64(seconds % 60))
        }
        return String(format: "%lld:%02lld", Int64(seconds / 60), Int64(seconds % 60))
    }
}
