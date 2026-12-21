import Foundation
import ImageIO

enum PanoramaMetadata {
    static func detect(_ url: URL, video: Bool) async -> Bool {
        let task = Task.detached(priority: .utility) {
            video ? ((try? sphericalVideo(url)) == true) : sphericalImage(url)
        }
        return await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    static func sphericalImage(_ url: URL) -> Bool {
        guard url.pathExtension.lowercased() != "svg",
              let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let metadata = CGImageSourceCopyMetadataAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil)
        else { return false }
        let key = "http://ns.google.com/photos/1.0/panorama/"
        var values: [String: String] = [:]
        CGImageMetadataEnumerateTagsUsingBlock(metadata, nil, nil) { _, tag in
            if CGImageMetadataTagCopyNamespace(tag) as String? == key,
               let name = CGImageMetadataTagCopyName(tag) as String?,
               let value = CGImageMetadataTagCopyValue(tag) as? String {
                values[name] = value
            }
            return true
        }
        guard values["ProjectionType"]?.lowercased() == "equirectangular",
              values["UsePanoramaViewer"]?.lowercased() != "false" else { return false }
        for (full, cropped) in [("FullPanoWidthPixels", "CroppedAreaImageWidthPixels"),
                                 ("FullPanoHeightPixels", "CroppedAreaImageHeightPixels")] {
            if let a = values[full], let b = values[cropped], Int(a) != Int(b) { return false }
        }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        guard let width = properties?[kCGImagePropertyPixelWidth] as? Int,
              let height = properties?[kCGImagePropertyPixelHeight] as? Int, height > 0 else { return false }
        return abs(Double(width) / Double(height) - 2) < 0.02
    }

    private static let sphericalUUID: [UInt8] = [
        0xff, 0xcc, 0x82, 0x63, 0xf8, 0x55, 0x4a, 0x93, 0x88, 0x14, 0x58, 0x7a, 0x02, 0x52, 0x1f, 0xdd
    ]

    static func sphericalVideo(_ url: URL) throws -> Bool {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let end = try file.seekToEnd()
        let reader = BoxReader(file: file)
        for movie in try reader.boxes(0..<end) where movie.type == "moov" {
            for track in try reader.boxes(movie.payload) where track.type == "trak" {
                let children = try reader.boxes(track.payload)
                if let media = children.first(where: { $0.type == "mdia" }),
                   let handler = try reader.child("hdlr", of: media),
                   handler.payload.count >= 12,
                   try reader.read(handler.payload.lowerBound + 8, count: 4).elementsEqual("vide".utf8) {
                    for box in children where box.type == "uuid" && (17...65_552).contains(box.payload.count) {
                        let payload = try reader.read(box.payload.lowerBound, count: box.payload.count)
                        if payload.starts(with: sphericalUUID),
                           sphericalXML(Data(payload.dropFirst(sphericalUUID.count))) { return true }
                    }
                    if try sphericalSampleEntry(media, reader: reader) { return true }
                }
            }
        }
        return false
    }

    private static func sphericalSampleEntry(_ media: Box, reader: BoxReader) throws -> Bool {
        guard let info = try reader.child("minf", of: media),
              let table = try reader.child("stbl", of: info),
              let descriptions = try reader.child("stsd", of: table), descriptions.payload.count >= 8
        else { return false }
        let entries = try reader.boxes((descriptions.payload.lowerBound + 8)..<descriptions.payload.upperBound)
        guard entries.count == 1, let entry = entries.first, entry.payload.count >= 78 else { return false }
        let extensions = try reader.boxes((entry.payload.lowerBound + 78)..<entry.payload.upperBound)
        if let stereo = extensions.first(where: { $0.type == "st3d" }) {
            guard stereo.payload.count >= 5, try reader.read(stereo.payload.lowerBound + 4, count: 1).first == 0
            else { return false }
        }
        guard let spherical = extensions.first(where: { $0.type == "sv3d" }),
              let projection = try reader.child("proj", of: spherical),
              let rect = try reader.child("equi", of: projection), rect.payload.count == 20 else { return false }
        // Nonzero edge bounds describe a cropped projection.
        return try reader.read(rect.payload.lowerBound, count: 20).allSatisfy { $0 == 0 }
    }

    static func sphericalXML(_ data: Data) -> Bool {
        guard data.count <= 65_536, let xml = String(data: data, encoding: .utf8),
              !xml.contains("<!DOCTYPE") else { return false }
        let values = SphericalXML()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = values
        guard parser.parse() else { return false }
        return values.fields["Spherical"] == "true" && values.fields["Stitched"] != "false" &&
            values.fields["ProjectionType"] == "equirectangular" &&
            (values.fields["StereoMode"] ?? "mono") == "mono" &&
            values.fields["CroppedAreaImageWidthPixels"] == nil &&
            values.fields["CroppedAreaImageHeightPixels"] == nil
    }
}

private final class SphericalXML: NSObject, XMLParserDelegate {
    private var current: String?
    private var value = ""
    private(set) var fields: [String: String] = [:]

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        current = namespaceURI == "http://ns.google.com/videos/1.0/spherical/" ? name : nil
        value = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if current != nil { value += string }
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        if current == name {
            fields[name] = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        current = nil
    }
}

private struct Box {
    let type: String
    let payload: Range<UInt64>
}

private final class BoxReader {
    private let file: FileHandle
    private var remaining = 512

    init(file: FileHandle) { self.file = file }

    func read(_ offset: UInt64, count: Int) throws -> Data {
        try file.seek(toOffset: offset)
        return try file.read(upToCount: count) ?? Data()
    }

    func child(_ type: String, of parent: Box) throws -> Box? {
        try boxes(parent.payload).first { $0.type == type }
    }

    func boxes(_ range: Range<UInt64>) throws -> [Box] {
        var boxes = [Box]()
        var offset = range.lowerBound
        while remaining > 0, range.upperBound - offset >= 8 {
            try Task.checkCancellation()
            remaining -= 1
            let header = try read(offset, count: 8)
            guard header.count == 8 else { break }
            let type = String(decoding: header[4..<8], as: UTF8.self)
            var headerSize: UInt64 = 8
            var size = header.prefix(4).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            if size == 1 {
                guard range.upperBound - offset >= 16 else { break }
                let extended = try read(offset + 8, count: 8)
                guard extended.count == 8 else { break }
                size = extended.reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                headerSize = 16
            } else if size == 0 {
                size = range.upperBound - offset
            }
            guard size >= headerSize, size <= range.upperBound - offset else { break }
            boxes.append(Box(type: type, payload: (offset + headerSize)..<(offset + size)))
            offset += size
        }
        return boxes
    }
}
