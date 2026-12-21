import AppKit
import AVFoundation
import Combine
import MediaToolbox
import VideoToolbox
import XCTest
@testable import LumaView

final class VideoFormatTests: XCTestCase {
    @MainActor
    func testCompatibilityMatrixInViewerWindow() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let root = environment["LUMAVIEW_VIDEO_FIXTURES_DIR"],
              let vlc = environment["LUMAVIEW_TEST_VLC_APP"] else {
            throw XCTSkip("Set LUMAVIEW_VIDEO_FIXTURES_DIR and LUMAVIEW_TEST_VLC_APP to run the video matrix.")
        }
        UserDefaults.standard.register(defaults: ["VLCApplicationPath": vlc])
        let directory = URL(fileURLWithPath: root)
        let directories = ["originals", "generated"].map { directory.appendingPathComponent($0) }
        _ = NSApplication.shared
        let viewer = ViewerDelegate()
        viewer.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        defer { viewer.chrome.video?.close(); viewer.window?.orderOut(nil) }
        let reader = MetadataReader.shared

        for folder in directories {
            let entries = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                .filter { !$0.lastPathComponent.hasPrefix(".") }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            for url in entries {
                let file = url.lastPathComponent
                FileHandle.standardError.write(Data("MATRIX START | \(file)\n".utf8))
                viewer.application(NSApplication.shared, open: [url])
                let listed = await wait {
                    !viewer.model.loading && viewer.model.selected?.url == url && viewer.model.files.count == entries.count
                }
                XCTAssertTrue(listed, file)
                let basic = await reader.file(url)
                let report = await reader.video(url, file: basic)
                let codecs = report.summary.filter { $0.key == "编码" }.map(\.value)
                let detail = report.resolutionText != nil && !codecs.isEmpty && report.summary.contains { $0.key == "时长" }
                XCTAssertTrue(detail, file)
                let thumbnail = await ImagePipeline.shared.thumbnail(url, video: true)
                XCTAssertNotNil(thumbnail?.image, file)

                let started = await wait(seconds: 15) {
                    viewer.chrome.video?.isReady == true || viewer.chrome.video?.failure != nil
                }
                guard started, let session = viewer.chrome.video, session.isReady else {
                    XCTFail("\(file): \(viewer.chrome.video?.failure ?? "未就绪")")
                    print("MATRIX | \(file) | list=\(listed) poster=\(thumbnail?.image != nil) metadata=\(detail) play=false")
                    continue
                }
                let engine = session.fallback == nil ? "AVPlayer" : "VLC"
                let expectedNative = ["sample-h264.mp4", "isom-avc1-aac.mp4", "isom-hvc1-aac.mp4"].contains(file)
                let nativeAV1 = file.hasPrefix("av1-") && file.hasSuffix(".mp4")
                    && VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)
                if expectedNative || nativeAV1 { XCTAssertNil(session.fallback, file) }
                let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
                let nativeAudio = AudioProbe()
                if let item = session.item {
                    item.add(output)
                    try await nativeAudio.install(on: item)
                }
                let moving = await wait { session.elapsed >= 0.5 && session.isPlaying }
                let nativeFrame = session.item.flatMap { output.copyPixelBuffer(forItemTime: $0.currentTime(), itemTimeForDisplay: nil) } != nil
                let fallbackState = await session.fallback?.state()
                let frames = fallbackState?.video_frames ?? 0
                let audio = fallbackState?.audio_buffers ?? 0
                let nativeAudioFrames = nativeAudio.frames
                XCTAssertTrue(engine == "VLC" ? audio > 0 : nativeAudioFrames > 0, "\(file): 无音频样本送入播放链")
                let rendered = engine == "VLC" ? frames > 2 : nativeFrame
                XCTAssertTrue(moving && rendered, file)
                session.togglePlayback()
                let paused = await wait { !session.isPlaying }
                if paused && file == "sample-uppercase.FLV" {
                    // Allow the final decoder timestamp to settle before checking idle updates.
                    try await Task.sleep(for: .milliseconds(500))
                    var updates = 0
                    let observation = session.objectWillChange.sink { updates += 1 }
                    try await Task.sleep(for: .seconds(2))
                    observation.cancel()
                    print("Paused VLC updates in 2s: \(updates)")
                    XCTAssertLessThanOrEqual(updates, 1, "A paused session should not repeatedly publish unchanged values")
                }
                let target = session.duration * 0.57
                session.seek(to: target)
                let sought = await wait {
                    let current = engine == "VLC" ? session.elapsed : session.player.currentTime().seconds
                    return abs(current - target) < 0.6
                }
                let pausedTime = engine == "VLC" ? session.elapsed : session.player.currentTime().seconds
                let earlier = max(0, pausedTime - 3)
                session.seek(by: -3)
                let rewound = await wait {
                    let current = engine == "VLC" ? session.elapsed : session.player.currentTime().seconds
                    return abs(current - earlier) < 0.6 && !session.isPlaying
                }
                XCTAssertTrue(rewound, "\(file): 后退 3 秒后应保持暂停")
                session.togglePlayback()
                let resumed = await wait { session.isPlaying && session.elapsed > earlier + 0.12 }
                let later = min(session.duration, session.elapsed + 3)
                session.seek(by: 3)
                let advanced = await wait { session.isPlaying && abs(session.elapsed - later) < 0.6 }
                XCTAssertTrue(advanced, "\(file): 快进 3 秒后应继续播放")
                XCTAssertTrue(paused && sought && resumed, "\(file): pause=\(paused) seek=\(sought) resume=\(resumed)")
                let backend = session.fallback
                session.seek(to: session.duration - 0.3)
                let ended = await wait { !session.isPlaying && session.elapsed >= session.duration - 0.5 }
                var released = false
                if let backend {
                    released = await backend.state() == nil
                    XCTAssertTrue(released, file)
                } else {
                    session.item?.remove(output)
                }
                XCTAssertTrue(ended, file)
                print("MATRIX | \(file) | list=\(listed) poster=\(thumbnail?.image != nil) detail=\(detail) codecs=\(codecs.joined(separator: ",")) | \(engine) frame=\(rendered) pause=\(paused) seek=\(sought) resume=\(resumed) playedAudioBuffers=\(audio) nativeAudioFrames=\(nativeAudioFrames) end=\(ended) releaseAtEnd=\(released)")
            }
        }
        let legacy = directories[0].appendingPathComponent("sample-uppercase.FLV")
        let native = directories[0].appendingPathComponent("sample-h264.mp4")
        for _ in 0..<6 {
            viewer.application(NSApplication.shared, open: [legacy])
            try await Task.sleep(for: .milliseconds(50))
            viewer.application(NSApplication.shared, open: [native])
        }
        let switched = await wait(seconds: 10) {
            viewer.model.selected?.url == native && viewer.chrome.video?.item != nil && viewer.chrome.video?.isReady == true
        }
        XCTAssertTrue(switched)
        print("MATRIX | rapidSwitch=\(switched)")
    }

    @MainActor
    private func wait(seconds: Int = 5, until condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(30))
        }
        return condition()
    }
}


// Observe actual PCM pulls in the native playback path without changing production playback.
private final class AudioProbe {
    private let lock = NSLock()
    private var count: CMItemCount = 0
    var frames: CMItemCount { lock.withLock { count } }

    @MainActor
    func install(on item: AVPlayerItem) async throws {
        guard let track = try await item.asset.loadTracks(withMediaType: .audio).first else { return }
        let parameters = AVMutableAudioMixInputParameters(track: track)
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passUnretained(self).toOpaque(),
            init: { _, context, storage in
                if let context {
                    storage.pointee = Unmanaged<AudioProbe>.fromOpaque(context).retain().toOpaque()
                }
            },
            finalize: { tap in
                Unmanaged<AudioProbe>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release()
            },
            prepare: nil,
            unprepare: nil,
            process: { tap, requested, _, buffers, received, flags in
                guard MTAudioProcessingTapGetSourceAudio(tap, requested, buffers, flags, nil, received) == noErr else { return }
                let probe = Unmanaged<AudioProbe>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                probe.lock.withLock { probe.count += received.pointee }
            }
        )
        var tap: MTAudioProcessingTap?
        XCTAssertEqual(MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks,
                                                   kMTAudioProcessingTapCreationFlag_PostEffects, &tap), noErr)
        parameters.audioTapProcessor = tap
        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        item.audioMix = mix
    }
}
