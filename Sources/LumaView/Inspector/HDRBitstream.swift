import AVFoundation
import CoreMedia
import Foundation

struct HDRBitstream: OptionSet {
    let rawValue: UInt8

    static let vivid = Self(rawValue: 1 << 0)
    static let hdr10Plus = Self(rawValue: 1 << 1)
    static let masteringDisplay = Self(rawValue: 1 << 2)
    static let contentLight = Self(rawValue: 1 << 3)

    /// Compressed samples only. Do this on demand for the inspector, never for playback.
    static func inspect(_ asset: AVAsset, track: AVAssetTrack, transfer: String?) throws -> Self {
        guard transfer == kCMFormatDescriptionTransferFunction_ITU_R_2100_HLG as String ||
              transfer == kCMFormatDescriptionTransferFunction_SMPTE_ST_2084_PQ as String else { return [] }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }
        defer { reader.cancelReading() }
        var result: Self = []
        var remaining = 24 * 1024 * 1024
        for _ in 0..<16 {
            try Task.checkCancellation()
            guard let sample = output.copyNextSampleBuffer() else { break }
            guard let format = CMSampleBufferGetFormatDescription(sample),
                  [kCMVideoCodecType_HEVC, 0x68657631].contains(format.mediaSubType.rawValue),
                  let block = CMSampleBufferGetDataBuffer(sample) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            guard length <= remaining else { break }
            remaining -= length
            let key = kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms as String
            let atoms = CMFormatDescriptionGetExtension(format, extensionKey: key as CFString) as? [String: Data]
            guard let config = atoms?["hvcC"], config.count >= 23, config[0] == 1 else { continue }
            result.formUnion(scan(block, lengthField: Int(config[21] & 3) + 1))
        }
        return result
    }

    static func scan(_ block: CMBlockBuffer, lengthField: Int) -> Self {
        guard (1...4).contains(lengthField) else { return [] }
        let count = CMBlockBufferGetDataLength(block)
        var offset = 0
        var result: Self = []
        var header = [UInt8](repeating: 0, count: lengthField + 2)
        while count - offset >= header.count {
            guard CMBlockBufferCopyDataBytes(block, atOffset: offset, dataLength: header.count,
                                             destination: &header) == noErr else { break }
            let size = header.prefix(lengthField).reduce(0) { $0 * 256 + Int($1) }
            offset += lengthField
            guard size >= 2, size <= count - offset else { break }
            let type = (header[lengthField] >> 1) & 63
            if (type == 39 || type == 40), size > 2, size <= 64 * 1024 {
                var escaped = [UInt8](repeating: 0, count: size - 2)
                if CMBlockBufferCopyDataBytes(block, atOffset: offset + 2, dataLength: escaped.count,
                                              destination: &escaped) == noErr {
                    result.formUnion(parseSEI(escaped))
                }
            }
            offset += size
        }
        return result
    }

    static func parseSEI(_ escaped: [UInt8]) -> Self {
        var bytes = [UInt8]()
        bytes.reserveCapacity(escaped.count)
        var zeros = 0
        for byte in escaped {
            if zeros == 2 && byte == 3 {
                zeros = 0
                continue
            }
            bytes.append(byte)
            zeros = byte == 0 ? zeros + 1 : 0
        }

        var offset = 0
        func extendedValue() -> Int? {
            var value = 0
            while offset < bytes.count {
                let byte = bytes[offset]
                offset += 1
                value += Int(byte)
                if byte < 255 { return value }
            }
            return nil
        }

        var result: Self = []
        while offset + 1 < bytes.count {
            guard let type = extendedValue(), let size = extendedValue(),
                  size <= bytes.count - offset else { break }
            let payload = bytes[offset ..< offset + size]
            switch type {
            case 4 where size > 5 && payload.starts(with: [0x26, 0, 4, 0, 5]): result.insert(.vivid)
            case 4 where size > 6 && payload.starts(with: [0xB5, 0, 0x3C, 0, 1, 4]): result.insert(.hdr10Plus)
            case 137 where size == 24: result.insert(.masteringDisplay)
            case 144 where size == 4: result.insert(.contentLight)
            default: break
            }
            offset += size
        }
        return result
    }
}
