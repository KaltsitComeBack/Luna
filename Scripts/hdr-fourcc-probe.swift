// Run with xcrun swift Scripts/hdr-fourcc-probe.swift <HEVC video>.
// Read-only first-sample diagnostic. The alternative description exists only in RAM.
import AVFoundation
import CoreMedia
import VideoToolbox

private final class DecodeResult {
    var status: OSStatus?
    var size: [Int]?
}

private func decode(_ sample: CMSampleBuffer, format: CMVideoFormatDescription) {
    let result = DecodeResult()
    var callback = VTDecompressionOutputCallbackRecord(decompressionOutputCallback: { ctx, _, status, _, image, _, _ in
        guard let ctx else { return }
        let result = Unmanaged<DecodeResult>.fromOpaque(ctx).takeUnretainedValue()
        result.status = status
        result.size = image.map { [CVPixelBufferGetWidth($0), CVPixelBufferGetHeight($0)] }
    }, decompressionOutputRefCon: Unmanaged.passUnretained(result).toOpaque())
    var session: VTDecompressionSession?
    let makeStatus = VTDecompressionSessionCreate(allocator: kCFAllocatorDefault, formatDescription: format,
        decoderSpecification: nil, imageBufferAttributes: nil, outputCallback: &callback, decompressionSessionOut: &session)
    print("format", format.mediaSubType, "create", makeStatus)
    guard let session, let bitstream = sample.dataBuffer else { return }
    defer { VTDecompressionSessionInvalidate(session) }
    var entry = CMSampleTimingInfo(duration: sample.duration, presentationTimeStamp: sample.presentationTimeStamp,
                                   decodeTimeStamp: sample.decodeTimeStamp)
    var sampleSize = sample.totalSampleSize
    var adapted: CMSampleBuffer?
    let wrapStatus = CMSampleBufferCreateReady(allocator: kCFAllocatorDefault, dataBuffer: bitstream, formatDescription: format,
        sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &entry, sampleSizeEntryCount: 1,
        sampleSizeArray: &sampleSize, sampleBufferOut: &adapted)
    guard wrapStatus == noErr, let adapted else { print("wrap", wrapStatus); return }
    let decodeStatus = VTDecompressionSessionDecodeFrame(session, sampleBuffer: adapted, flags: [], frameRefcon: nil, infoFlagsOut: nil)
    VTDecompressionSessionFinishDelayedFrames(session)
    VTDecompressionSessionWaitForAsynchronousFrames(session)
    print("decode", decodeStatus, "callback", result.status as Any, "pixels", result.size as Any)
}

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: xcrun swift Scripts/hdr-fourcc-probe.swift HEVC_VIDEO\n", stderr)
    exit(2)
}
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let asset = AVURLAsset(url: url)
guard let track = try await asset.loadTracks(withMediaType: .video).first else {
    fputs("No video track.\n", stderr)
    exit(1)
}
let reader = try AVAssetReader(asset: asset)
let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
output.alwaysCopiesSampleData = false
reader.add(output)
guard reader.startReading() else {
    print("compressed reader failed", reader.error as Any)
    exit(1)
}
defer { reader.cancelReading() }
var foundSample = false
for _ in 0..<16 {
    guard let sample = output.copyNextSampleBuffer() else { print("reader ended", reader.status.rawValue, reader.error as Any); break }
    guard let buffer = sample.dataBuffer, CMBlockBufferGetDataLength(buffer) > 0,
          let original = sample.formatDescription else { continue }
    guard [kCMVideoCodecType_HEVC, 0x68657631].contains(original.mediaSubType.rawValue) else {
        fputs("The first video track is not HEVC.\n", stderr)
        exit(1)
    }
    decode(sample, format: original)
    let size = CMVideoFormatDescriptionGetDimensions(original)
    var alternate: CMVideoFormatDescription?
    let result = CMVideoFormatDescriptionCreate(allocator: kCFAllocatorDefault, codecType: kCMVideoCodecType_HEVC,
        width: size.width, height: size.height, extensions: CMFormatDescriptionGetExtensions(original),
        formatDescriptionOut: &alternate)
    print("alternate description", result)
    if let alternate { decode(sample, format: alternate) }
    foundSample = true
    break
}
if !foundSample {
    fputs("No compressed video sample in the initial read window.\n", stderr)
    exit(1)
}
