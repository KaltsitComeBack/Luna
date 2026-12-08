import SwiftUI

@MainActor
struct LivePhotoView: View {
    let url: URL
    let controls: ImageControls
    @ObservedObject var session: LivePhotoSession

    var body: some View {
        Group {
            if let contents = session.contents {
                ImageCanvas(url: contents.still, controls: controls,
                            motionPlayer: session.showingMotion ? session.video.player : nil,
                            accessibilityName: url.lastPathComponent)
                    .overlay(alignment: .topLeading) {
                        VStack(alignment: .leading, spacing: 5) {
                            liveButton
                            if let error = session.error {
                                Text("实况无法播放：\(error)")
                                    .font(.caption)
                                    .padding(6)
                                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                            }
                        }
                        .padding(14)
                    }
            } else if let error = session.error {
                ContentUnavailableView("无法打开实况照片", systemImage: "livephoto.slash", description: Text(error))
            } else {
                ProgressView("正在打开实况照片…")
            }
        }
    }

    @ViewBuilder private var liveButton: some View {
        let button = Button { session.playOnce() } label: {
            Label("实况", systemImage: session.showingMotion ? "livephoto.play" : "livephoto")
        }
        .accessibilityValue(session.showingMotion ? "播放中" : "静态照片")
        .help("播放一次。按住空格播放，松开显示静态照片。")
        if #available(macOS 26.0, *) {
            button.buttonStyle(.glass)
        } else {
            button.buttonStyle(.bordered).background(.regularMaterial, in: Capsule())
        }
    }
}
