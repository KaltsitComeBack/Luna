import AppKit
import AVFoundation
import SwiftUI

/// The ordinary movie surface takes the original AVPlayer output directly.
/// Avoid wrapping this view in drawingGroup(), a snapshot, or a color filter.
private struct MovieSurface: NSViewRepresentable {
    final class SurfaceView: NSView {
        let movieLayer = AVPlayerLayer()

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            movieLayer.videoGravity = .resizeAspect
            movieLayer.backgroundColor = NSColor.black.cgColor
            layer = movieLayer
            wantsLayer = true
        }

        required init?(coder: NSCoder) { return nil }
    }

    let player: AVPlayer

    func makeNSView(context: Context) -> SurfaceView {
        let view = SurfaceView(frame: .zero)
        view.movieLayer.player = player
        return view
    }

    func updateNSView(_ view: SurfaceView, context: Context) {
        if view.movieLayer.player !== player { view.movieLayer.player = player }
    }

    static func dismantleNSView(_ view: SurfaceView, coordinator: ()) {
        view.movieLayer.player = nil
    }
}

@MainActor
struct NativeVideoView: View {
    let url: URL
    let spherical: Bool
    let resetView: Int
    let onPanoramaFailure: () -> Void
    @StateObject private var session = VideoSession()

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if spherical {
                    PanoramaSurface(item: session.item, playing: session.player.timeControlStatus == .playing,
                                    frameRevision: session.frameRevision, reset: resetView, onFailure: onPanoramaFailure)
                        .id(url)
                } else {
                    MovieSurface(player: session.player)
                        .accessibilityLabel("视频画面")
                        .onTapGesture(count: 2) { NSApp.keyWindow?.toggleFullScreen(nil) }
                }
                if let failure = session.failure {
                    VStack(spacing: 10) {
                        Image(systemName: "film")
                            .font(.title)
                        Text("无法播放视频").font(.headline)
                        Text(verbatim: failure)
                            .multilineTextAlignment(.center)
                            .textSelection(.enabled)
                        Button("重新打开") { session.open(url) }
                    }
                    .padding(20)
                    .foregroundStyle(.white)
                } else if !session.isReady {
                    ProgressView("正在打开视频…")
                        .colorScheme(.dark)
                }
            }
            .background(Color.black)
            VideoTransport(session: session)
        }
        .onAppear { session.open(url) }
        .onChange(of: url) { _, next in session.open(next) }
        .onDisappear { session.close() }
    }
}

@MainActor
private struct VideoTransport: View {
    @ObservedObject var session: VideoSession
    @State private var scrubbing = false
    @State private var seekPosition: Double = 0

    var body: some View {
        HStack(spacing: 9) {
            Button {
                session.togglePlayback()
            } label: {
                Image(systemName: session.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 18)
            }
            .accessibilityLabel(session.isPlaying ? "暂停" : "播放")
            .help("播放或暂停（空格）")
            .keyboardShortcut(.space, modifiers: [])
            .disabled(!session.isReady)

            Text(verbatim: Self.time(scrubbing ? seekPosition : session.elapsed))
                .monospacedDigit()
                .fixedSize()
            Slider(
                value: Binding(
                    get: { scrubbing ? seekPosition : min(session.elapsed, session.duration) },
                    set: { seekPosition = $0; if !scrubbing { session.seek(to: $0) } }
                ),
                in: 0...max(0.01, session.duration),
                onEditingChanged: { editing in
                    if editing {
                        seekPosition = min(session.elapsed, session.duration)
                        scrubbing = true
                    } else if scrubbing {
                        scrubbing = false
                        session.seek(to: seekPosition)
                    }
                }
            )
            .frame(minWidth: 42)
            .disabled(!session.isReady || session.duration <= 0)
            .accessibilityLabel("播放进度")
            Text(verbatim: session.duration > 0 ? Self.time(session.duration) : "–:––")
                .monospacedDigit()
                .fixedSize()
            Divider().frame(height: 16)
            Button {
                session.toggleMute()
            } label: {
                Image(systemName: session.muted || session.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .frame(width: 18)
            }
            .accessibilityLabel(session.muted ? "取消静音" : "静音")
            Slider(value: Binding(
                get: { session.muted ? 0 : Double(session.volume) },
                set: { session.setVolume($0) }
            ), in: 0...1)
            .frame(width: 48)
            .accessibilityLabel("音量")

            Menu {
                ForEach([Float(0.5), 0.75, 1, 1.25, 1.5, 2], id: \.self) { value in
                    Button {
                        session.setSpeed(value)
                    } label: {
                        if value == session.speed {
                            Label(Self.rate(value), systemImage: "checkmark")
                        } else {
                            Text(verbatim: Self.rate(value))
                        }
                    }
                }
            } label: {
                Text(verbatim: Self.rate(session.speed))
                    .monospacedDigit()
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("播放速度")
            Button {
                NSApp.keyWindow?.toggleFullScreen(nil)
            } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
            }
            .accessibilityLabel("切换全屏")
            .help("切换全屏")
        }
        .buttonStyle(.borderless)
        .font(.callout)
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .background(.bar)
        .onChange(of: session.isReady) { _, ready in
            if !ready { scrubbing = false }
        }
    }

    private static func rate(_ speed: Float) -> String {
        String(format: "%g×", Double(speed))
    }

    private static func time(_ seconds: Double) -> String {
        let value = Int(min(max(0, seconds.rounded(.down)), Double(Int32.max)))
        let h = value / 3600
        let m = value / 60 % 60
        let s = value % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}
