import AVFoundation
import AudioToolbox
import CoreMedia
import Foundation

extension MetadataReader {
    func video(_ url: URL, file: MediaReport, inspectHDR: Bool = true) async -> MediaReport {
        var report = file
        if let brand = Self.majorBrand(url) { report.add("容器", "主品牌（ftyp）", brand) }
        let asset = AVURLAsset(url: url)
        return await withTaskCancellationHandler {
            do {
                let tracks = try await asset.load(.tracks)
                if !tracks.contains(where: { $0.mediaType == .video }),
                   let fallback = await LegacyVideo.metadata(url) {
                    return Self.videoReport(fallback, report: report)
                }
                if let duration = try? await asset.load(.duration), duration.seconds.isFinite, duration.seconds >= 0 {
                    report.add("容器", "时长", String(format: "%.3f s", duration.seconds))
                }
                var counts: [AVMediaType: Int] = [:]
                for track in tracks {
                    try Task.checkCancellation()
                    guard track.mediaType == .video || track.mediaType == .audio else { continue }
                    counts[track.mediaType, default: 0] += 1
                    let number = counts[track.mediaType, default: 1]
                    let section = (track.mediaType == .video ? "视频轨 " : "音频轨 ") + String(number)
                    if let rate = try? await track.load(.estimatedDataRate), rate.isFinite, rate > 0 {
                        report.add(section, "估计码率", String(format: "%.3f Mb/s", Double(rate) / 1_000_000))
                    }
                    if track.mediaType == .video {
                        if let fps = try? await track.load(.nominalFrameRate), fps.isFinite, fps > 0 {
                            report.add(section, "标称帧率", String(format: "%.5g fps", Double(fps)))
                        }
                        if let size = try? await track.load(.naturalSize),
                           let transform = try? await track.load(.preferredTransform) {
                            let rect = CGRect(origin: .zero, size: size).applying(transform).standardized
                            if let w = Int(exactly: rect.width.rounded()), let h = Int(exactly: rect.height.rounded()) {
                                report.dimensions(width: w, height: h, section: section)
                            }
                        }
                    }
                    let descriptions = (try? await track.load(.formatDescriptions)) ?? []
                    let signal: HDRBitstream
                    if inspectHDR, track.mediaType == .video, descriptions.count == 1,
                       let format = descriptions.first,
                       ["hvc1", "hev1"].contains(Self.codecCode(format)),
                       let transfer = CMFormatDescriptionGetExtension(
                           format, extensionKey: kCMFormatDescriptionExtension_TransferFunction
                       ) as? String {
                        signal = (try? HDRBitstream.inspect(asset, track: track, transfer: transfer)) ?? []
                    } else {
                        signal = []
                    }
                    for (index, description) in descriptions.enumerated() {
                        let label = descriptions.count == 1 ? section : "\(section) · 格式 \(index + 1)"
                        Self.describe(description, section: label, video: track.mediaType == .video, signal: signal, report: &report)
                    }
                    let items = (try? await track.load(.metadata)) ?? []
                    await Self.tags(items, section: section, report: &report)
                }
                if let formats = try? await asset.load(.availableMetadataFormats) {
                    for format in formats {
                        try Task.checkCancellation()
                        let items = (try? await asset.loadMetadata(for: format)) ?? []
                        await Self.tags(items, section: format.rawValue, report: &report)
                    }
                }
            } catch {
                if let fallback = await LegacyVideo.metadata(url) {
                    return Self.videoReport(fallback, report: report)
                }
                if !Task.isCancelled { report.notes.append(error.localizedDescription) }
            }
            return report
        } onCancel: {
            asset.cancelLoading()
        }
    }

    private static func videoReport(_ info: LegacyVideo.Info, report file: MediaReport) -> MediaReport {
        var report = file
        if let duration = info.duration { report.add("容器", "时长", String(format: "%.3f s", duration)) }
        var videoNumber = 0
        var audioNumber = 0
        for track in info.tracks {
            if track.video {
                videoNumber += 1
                let section = "视频轨 \(videoNumber)"
                report.add(section, "编码", track.codec)
                if track.width > 0, track.height > 0 {
                    report.dimensions(width: track.width, height: track.height, section: section)
                }
                if track.fps > 0 { report.add(section, "标称帧率", String(format: "%.5g fps", track.fps)) }
            } else {
                audioNumber += 1
                let section = "音频轨 \(audioNumber)"
                report.add(section, "编码", track.codec)
                if track.channels > 0 { report.add(section, "声道数", String(track.channels)) }
                if track.sampleRate > 0 { report.add(section, "采样率", "\(track.sampleRate) Hz") }
            }
        }
        return report
    }

    private static func tags(_ items: [AVMetadataItem], section: String, report: inout MediaReport) async {
        for item in items {
            guard !Task.isCancelled else { return }
            guard report.acceptsRawFields else { report.markTruncated(); return }
            let name = item.identifier?.rawValue ?? MediaReport.text(item.key) ?? "未命名标签"
            let key = item.extendedLanguageTag.map { "\(name) [\($0)]" } ?? name
            guard let value = try? await item.load(.value) else { continue }
            report.flatten(value, group: section, path: key)
            guard let text = MediaReport.text(value) else { continue }
            let label: String?
            switch name {
            case AVMetadataIdentifier.quickTimeMetadataMake.rawValue: label = "设备品牌"
            case AVMetadataIdentifier.quickTimeMetadataModel.rawValue: label = "设备型号"
            case AVMetadataIdentifier.quickTimeMetadataCreationDate.rawValue: label = "拍摄时间"
            case AVMetadataIdentifier.quickTimeMetadataLocationISO6709.rawValue: label = "位置（ISO 6709）"
            default:
                switch item.commonKey?.rawValue {
                case "make": label = "设备品牌"
                case "model": label = "设备型号"
                case "creationDate": label = "媒体创建时间"
                default: label = nil
                }
            }
            if let label, !report.summary.contains(where: { $0.key == label && $0.value == text }) {
                report.add("拍摄", label, text)
            }
        }
    }

    private static func majorBrand(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let bytes = try? handle.read(upToCount: 12), bytes.count == 12,
              String(decoding: bytes[4..<8], as: UTF8.self) == "ftyp" else { return nil }
        let size = bytes.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard size >= 16, bytes[8..<12].allSatisfy({ (32...126).contains($0) }) else { return nil }
        return String(decoding: bytes[8..<12], as: UTF8.self)
    }

    private static func codecCode(_ format: CMFormatDescription) -> String {
        let code = CMFormatDescriptionGetMediaSubType(format)
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> $0) }
        return bytes.allSatisfy { (32...126).contains($0) }
            ? String(decoding: bytes, as: UTF8.self)
            : String(format: "0x%08X", code)
    }

    private static func describe(_ format: CMFormatDescription, section: String, video: Bool,
                                 signal: HDRBitstream, report: inout MediaReport) {
        let fourCC = codecCode(format)
        let names = ["hvc1": "HEVC", "hev1": "HEVC", "avc1": "H.264", "avc3": "H.264",
                     "mp4v": "MPEG-4 Part 2", "dmb1": "Motion JPEG", "av01": "AV1", "apch": "ProRes 422 HQ", "apcn": "ProRes 422", "ap4h": "ProRes 4444",
                     "aac ": "AAC", "lpcm": "Linear PCM", "alac": "Apple Lossless"]
        report.add(section, "编码", names[fourCC].map { "\($0) (\(fourCC))" } ?? fourCC)
        let ext = CMFormatDescriptionGetExtensions(format) as? [String: Any] ?? [:]
        report.flatten(ext, group: section + " · Core Media")
        if !video {
            if let audio = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee {
                if audio.mSampleRate > 0 { report.add(section, "采样率", String(format: "%.6g Hz", audio.mSampleRate)) }
                if audio.mChannelsPerFrame > 0 { report.add(section, "声道数", String(audio.mChannelsPerFrame)) }
                if audio.mBitsPerChannel > 0 { report.add(section, "每声道位深", "\(audio.mBitsPerChannel) bit") }
            }
            return
        }
        let encoded = CMVideoFormatDescriptionGetDimensions(format)
        if encoded.width > 0, encoded.height > 0 { report.add(section, "编码尺寸", "\(encoded.width) × \(encoded.height)") }
        let primaries = ext[kCMFormatDescriptionExtension_ColorPrimaries as String] as? String
        let transfer = ext[kCMFormatDescriptionExtension_TransferFunction as String] as? String
        let matrix = ext[kCMFormatDescriptionExtension_YCbCrMatrix as String] as? String
        report.add(section, "色彩原色", primaries)
        report.add(section, "传递函数", transfer)
        report.add(section, "YCbCr 矩阵", matrix)
        let atoms = ext[kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms as String] as? [String: Any] ?? [:]
        if let depth = ext[kCMFormatDescriptionExtension_BitsPerComponent as String] as? NSNumber, depth.intValue > 0 {
            report.add(section, "分量位深", "\(depth) bit")
        } else if let config = atoms["hvcC"] as? Data, config.count >= 23, config[0] == 1,
                  (config[17] & 0xF8) == 0xF8, (config[18] & 0xF8) == 0xF8 {
            report.add(section, "亮度 / 色度位深（hvcC）", "\(8 + (config[17] & 7)) / \(8 + (config[18] & 7)) bit")
        }
        let staticHDR = ext[kCMFormatDescriptionExtension_MasteringDisplayColorVolume as String] != nil ||
            ext[kCMFormatDescriptionExtension_ContentLightLevelInfo as String] != nil ||
            atoms["mdcv"] != nil || atoms["clli"] != nil ||
            !signal.intersection([.masteringDisplay, .contentLight]).isEmpty
        report.add(section, "HDR 标记", hdrLabel(fourCC: fourCC, atoms: atoms, transfer: transfer,
                                                   primaries: primaries, staticHDR: staticHDR, signal: signal))
        if signal.contains(.vivid) { report.add(section, "码流动态元数据", "CUVA HDR Vivid v1（HEVC SEI / T.35）") }
        if signal.contains(.hdr10Plus) { report.add(section, "码流动态元数据", "HDR10+（ST 2094-40 / T.35）") }
    }

    static func hdrLabel(fourCC: String, atoms: [String: Any], transfer: String?,
                         primaries: String? = nil, staticHDR: Bool = false, signal: HDRBitstream = []) -> String? {
        if ["dvcC", "dvvC", "dvwC"].contains(where: { atoms[$0] != nil }) ||
            ["dvh1", "dvhe", "dva1", "dvav", "dav1"].contains(fourCC) {
            return "Dolby Vision"
        }
        if signal.contains(.vivid) { return "HDR Vivid" }
        if signal.contains(.hdr10Plus) { return "HDR10+" }
        if transfer == kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String { return "HLG" }
        if transfer == kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String {
            return staticHDR && primaries == kCMFormatDescriptionColorPrimaries_ITU_R_2020 as String
                ? "HDR10" : "PQ (ST 2084)"
        }
        let sdrTransfers = [kCMFormatDescriptionTransferFunction_ITU_R_709_2,
                            kCMFormatDescriptionTransferFunction_ITU_R_2020,
                            kCMFormatDescriptionTransferFunction_SMPTE_240M_1995,
                            kCMFormatDescriptionTransferFunction_sRGB,
                            kCMFormatDescriptionTransferFunction_UseGamma].map { $0 as String }
        return transfer.map(sdrTransfers.contains) == true ? "SDR" : nil
    }
}
