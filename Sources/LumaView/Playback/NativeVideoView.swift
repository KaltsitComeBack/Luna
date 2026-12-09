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

private struct LegacyMovieSurface: NSViewRepresentable {
    let playback: LegacyVideo.Playback
    func makeNSView(context: Context) -> NSView { playback.view }
    func updateNSView(_ view: NSView, context: Context) {}
}

@MainActor
struct NativeVideoView: View {
    let url: URL
    let spherical: Bool
    let resetView: Int
    let onPanoramaFailure: () -> Void
    let chrome: WindowChrome
    @StateObject private var session = VideoSession()

    var body: some View {
        ZStack {
            if let fallback = session.fallback {
                LegacyMovieSurface(playback: fallback)
                    .id(ObjectIdentifier(fallback))
                    .accessibilityLabel("视频画面")
                    .onTapGesture(count: 2) { NSApp.keyWindow?.toggleFullScreen(nil) }
            } else if spherical {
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
                    Button("重新打开") { session.open(url, allowFallback: true) }
                }
                .padding(20)
                .foregroundStyle(.white)
            } else if !session.isReady {
                ProgressView("正在打开视频…")
                    .colorScheme(.dark)
            }
        }
        .background(Color.black)
        .overlay(alignment: .bottom) {
            HoverBar(state: chrome.bottom, alignment: .bottom, height: 78) {
                VideoTransport(session: session, chrome: chrome.bottom)
                    .frame(maxWidth: 680)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 15)
            }
        }
        .onAppear {
            chrome.video = session
            session.open(url, allowFallback: true)
        }
        .onChange(of: url) { _, next in session.open(next, allowFallback: true) }
        .onDisappear {
            if chrome.video === session { chrome.video = nil }
            session.close()
        }
    }
}

@MainActor
private struct VideoTransport: View {
    @ObservedObject var session: VideoSession
    let chrome: ChromeEdge
    @State private var scrubbing = false
    @State private var changingVolume = false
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
            ), in: 0...1, onEditingChanged: { changingVolume = $0 })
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
        }
        .buttonStyle(.borderless)
        .font(.callout)
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .chromeGlass()
        .onChange(of: scrubbing || changingVolume) { _, value in chrome.setEditing(value) }
        .onDisappear { chrome.setEditing(false) }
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
