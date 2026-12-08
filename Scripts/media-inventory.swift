// Run with xcrun swift Scripts/media-inventory.swift <files...>.
// Local, read-only probe. Video SEI detection samples the start of each HEVC track.
import AppKit
import AVFoundation
import ImageIO
import UniformTypeIdentifiers

func fourCC(_ code: UInt32) -> String {
    String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }, as: UTF8.self)
}

func imageInfo(_ url: URL) -> [String: Any]? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
          let type = CGImageSourceGetType(source) else { return nil }
    let index = CGImageSourceGetPrimaryImageIndex(source)
    let count = CGImageSourceGetCount(source)
    let info = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any] ?? [:]
    var result: [String: Any] = ["kind": "image", "type": type as String, "images": count, "primary": index]
    for key in [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight, kCGImagePropertyDepth,
                kCGImagePropertyHasAlpha, kCGImagePropertyColorModel, kCGImagePropertyProfileName,
                kCGImagePropertyOrientation] {
        result[key as String] = info[key as String]
    }
    let global = CGImageSourceCopyProperties(source, nil) as? [String: Any] ?? [:]
    if let gif = global[kCGImagePropertyGIFDictionary as String] as? [String: Any] {
        result["imageIOLoopCount"] = gif[kCGImagePropertyGIFLoopCount as String]
    }
    result["publicHDRGainMap"] = CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, index, kCGImageAuxiliaryDataTypeHDRGainMap) != nil
    let thumbnailOptions: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceShouldAllowFloat: true,
        kCGImageSourceThumbnailMaxPixelSize: 2048
    ]
    if let preview = CGImageSourceCreateThumbnailAtIndex(source, index, thumbnailOptions as CFDictionary) {
        var details: [String: Any] = ["width": preview.width, "height": preview.height,
                                      "bitsPerComponent": preview.bitsPerComponent]
        details["alpha"] = [.first, .last, .premultipliedFirst, .premultipliedLast].contains(preview.alphaInfo)
        if #available(macOS 15.0, *) { details["headroom"] = preview.contentHeadroom }
        result["preview"] = details
    }
    if #available(macOS 15.0, *), type as String == UTType.heic.identifier,
       let expanded = CGImageSourceCreateImageAtIndex(source, index, [
           kCGImageSourceDecodeRequest: kCGImageSourceDecodeToHDR
       ] as CFDictionary) {
        result["explicitHDRDecode"] = ["bitsPerComponent": expanded.bitsPerComponent, "headroom": expanded.contentHeadroom]
    }
    return result
}

func seiTypes(_ nal: ArraySlice<UInt8>) -> Set<String> {
    var rbsp = [UInt8]()
    var zeros = 0
    for byte in nal.dropFirst(2) {
        if zeros == 2 && byte == 3 { zeros = 0; continue }
        rbsp.append(byte)
        zeros = byte == 0 ? zeros + 1 : 0
    }
    var offset = 0
    var types = Set<String>()
    func length() -> Int {
        var value = 0
        while offset < rbsp.count {
            let byte = rbsp[offset]
            offset += 1
            value += Int(byte)
            if byte != 255 { break }
        }
        return value
    }
    while offset + 1 < rbsp.count {
        let type = length()
        let size = length()
        guard size > 0 && size <= rbsp.count - offset else { break }
        let payload = rbsp[offset ..< offset + size]
        switch type {
        case 4 where payload.starts(with: [0x26, 0, 4, 0, 5]): types.insert("HDR Vivid T.35 (CUVA v1)")
        case 4 where payload.starts(with: [0xB5, 0, 0x3C, 0, 1, 4]): types.insert("HDR10+ T.35 (ST 2094-40)")
        case 137: types.insert("Mastering Display Colour Volume")
        case 144: types.insert("Content Light Level")
        default: break
        }
        offset += size
    }
    return types
}

func sampleHEVC(_ asset: AVAsset, _ track: AVAssetTrack, naluLength: Int) throws -> [String: Any] {
    let reader = try AVAssetReader(asset: asset)
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    output.alwaysCopiesSampleData = false
    guard reader.canAdd(output) else { return ["readError": "Track cannot be added"] }
    reader.add(output)
    guard reader.startReading() else { return ["readError": reader.error?.localizedDescription ?? "startReading failed"] }
    defer { reader.cancelReading() }
    var frames = 0
    var hits = [String: Int]()
    while frames < 120, let sample = output.copyNextSampleBuffer() {
        frames += 1
        guard let data = CMSampleBufferGetDataBuffer(sample) else { continue }
        var bytes = [UInt8](repeating: 0, count: CMBlockBufferGetDataLength(data))
        guard !bytes.isEmpty, CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: bytes.count,
                                                        destination: &bytes) == kCMBlockBufferNoErr else { continue }
        var found = Set<String>()
        var offset = 0
        while offset + naluLength <= bytes.count {
            let size = bytes[offset ..< offset + naluLength].reduce(0) { $0 * 256 + Int($1) }
            offset += naluLength
            guard size >= 2 && size <= bytes.count - offset else { break }
            let nalType = (bytes[offset] >> 1) & 63
            if nalType == 39 || nalType == 40 {
                found.formUnion(seiTypes(bytes[offset ..< offset + size]))
            } else if nalType == 62 {
                found.insert("HEVC NAL 62 (Dolby RPU signal when paired with Dolby configuration)")
            }
            offset += size
        }
        for type in found { hits[type, default: 0] += 1 }
    }
    var result: [String: Any] = ["samples": frames, "sampleHits": hits]
    if reader.status == .failed { result["readError"] = reader.error?.localizedDescription }
    return result
}

func videoInfo(_ url: URL) async throws -> [String: Any] {
    let asset = AVURLAsset(url: url)
    let tracks = try await asset.load(.tracks)
    let duration = try? await asset.load(.duration).seconds
    var result: [String: Any] = ["kind": "video", "playable": (try? await asset.load(.isPlayable)) ?? false]
    if let duration, duration.isFinite { result["duration"] = duration }
    var summaries = [[String: Any]]()
    for track in tracks {
        var info: [String: Any] = ["mediaType": track.mediaType.rawValue]
        var formats = [[String: Any]]()
        for format in try await track.load(.formatDescriptions) {
            let code = fourCC(format.mediaSubType.rawValue)
            var row: [String: Any] = ["codec": code]
            if track.mediaType == .video {
                let dimensions = CMVideoFormatDescriptionGetDimensions(format)
                row["encoded"] = [dimensions.width, dimensions.height]
                let extensions = CMFormatDescriptionGetExtensions(format) as? [String: Any] ?? [:]
                let atoms = extensions[kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms as String] as? [String: Any] ?? [:]
                row["atoms"] = atoms.keys.sorted()
                for key in [kCMFormatDescriptionExtension_ColorPrimaries, kCMFormatDescriptionExtension_TransferFunction,
                            kCMFormatDescriptionExtension_YCbCrMatrix, kCMFormatDescriptionExtension_BitsPerComponent] {
                    row[key as String] = extensions[key as String]
                }
                if let config = atoms["hvcC"] as? Data, config.count >= 23 {
                    let bytes = Array(config.prefix(23))
                    row["hevcDepth"] = [8 + (bytes[17] & 7), 8 + (bytes[18] & 7)]
                    row["hevcProfileIDC"] = bytes[1] & 31
                    do { row["bitstreamSample"] = try sampleHEVC(asset, track, naluLength: Int(bytes[21] & 3) + 1) }
                    catch { row["bitstreamSample"] = ["readError": error.localizedDescription] }
                }
                if let config = atoms["avcC"] as? Data, config.count >= 4 {
                    row["avcProfileIDC"] = Array(config.prefix(4))[1]
                }
                for name in ["dvcC", "dvvC", "dvwC", "cuvv"] {
                    if let value = atoms[name] as? Data {
                        row[name] = value.prefix(16).map { String(format: "%02X", $0) }.joined()
                    }
                }
            } else if track.mediaType == .audio,
                      let stream = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
                row["channels"] = stream.mChannelsPerFrame
                row["sampleRate"] = stream.mSampleRate
            }
            formats.append(row)
        }
        if track.mediaType == .video {
            let size = try await track.load(.naturalSize)
            let transform = try await track.load(.preferredTransform)
            let display = CGRect(origin: .zero, size: size).applying(transform).standardized
            info["display"] = [display.width, display.height]
            info["fps"] = try await track.load(.nominalFrameRate)
        }
        info["formats"] = formats
        summaries.append(info)
    }
    result["tracks"] = summaries
    return result
}

guard CommandLine.arguments.count > 1 else {
    fputs("Usage: xcrun swift Scripts/media-inventory.swift <files...>\n", stderr)
    exit(2)
}
let screens = NSScreen.screens.map { screen in
    ["name": screen.localizedName, "currentEDR": screen.maximumExtendedDynamicRangeColorComponentValue,
     "potentialEDR": screen.maximumPotentialExtendedDynamicRangeColorComponentValue] as [String: Any]
}
var files = [[String: Any]]()
for path in CommandLine.arguments.dropFirst() {
    let url = URL(fileURLWithPath: path)
    var row: [String: Any]
    if !FileManager.default.fileExists(atPath: url.path) {
        row = ["kind": "unavailable", "error": "File does not exist"]
    } else if url.pathExtension.lowercased() == "livp" {
        row = ["kind": "archive", "note": "Inspect members separately; no extraction performed"]
    } else if let image = imageInfo(url) {
        row = image
    } else {
        do { row = try await videoInfo(url) }
        catch { row = ["kind": "unavailable", "error": error.localizedDescription] }
    }
    row["file"] = url.lastPathComponent
    row["bytes"] = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
    files.append(row)
}
let output = try JSONSerialization.data(withJSONObject: ["screens": screens, "files": files], options: [.prettyPrinted, .sortedKeys])
FileHandle.standardOutput.write(output)
FileHandle.standardOutput.write(Data([10]))
