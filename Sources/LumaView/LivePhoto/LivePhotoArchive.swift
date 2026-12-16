import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers
import zlib

enum LivePhotoArchive {
    enum Problem: LocalizedError {
        case invalidArchive, invalidPair, invalidImage, tooLarge

        var errorDescription: String? {
            switch self {
            case .invalidArchive: return "无法读取此实况照片封装。"
            case .invalidPair: return "实况照片没有可唯一配对的图片和视频。"
            case .invalidImage: return "无法读取实况照片的静态图。"
            case .tooLarge: return "实况照片的成员大小超过支持范围。"
            }
        }
    }

    static func thumbnailSource(_ url: URL) throws -> CGImageSource {
        let zip = try Archive(url)
        return try stillSource(zip.read(zip.pair().still))
    }

    static func openStill(_ url: URL) throws -> LivePhotoContents {
        let zip = try Archive(url)
        let pair = try zip.pair()
        let stillBytes = try zip.read(pair.still)
        try Task.checkCancellation()
        let source = try stillSource(stillBytes)
        let type = CGImageSourceGetType(source) as String?
        let index = CGImageSourceGetPrimaryImageIndex(source)
        let hasGainMap = hasToneMapBrand(stillBytes)
            || CGImageSourceCopyAuxiliaryDataInfoAtIndex(source, index, kCGImageAuxiliaryDataTypeHDRGainMap) != nil
        try Task.checkCancellation()
        let directory = LivePhotoContents.root.appendingPathComponent("\(getpid())-\(UUID().uuidString)", isDirectory: true)
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let still = directory.appendingPathComponent(type == UTType.jpeg.identifier ? "still.jpg" : "still.heic")
        let motion = directory.appendingPathComponent("motion." + pair.motion.extensionName)
        do {
            try stillBytes.write(to: still)
            try Task.checkCancellation()
            // The original handle keeps the pair together even if the path is replaced.
            return LivePhotoContents(directory: directory, still: still, motion: motion, hasGainMap: hasGainMap) {
                try zip.read(pair.motion)
            }
        } catch {
            try? manager.removeItem(at: directory)
            throw error
        }
    }

    private static func stillSource(_ bytes: Data) throws -> CGImageSource {
        guard let source = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String),
              type == .jpeg || type == .heic || type == .heif,
              CGImageSourceGetCount(source) > 0 else { throw Problem.invalidImage }
        return source
    }

    private static func hasToneMapBrand(_ data: Data) -> Bool {
        guard data.count >= 16, data[4..<8].elementsEqual("ftyp".utf8) else { return false }
        let boxSize = data.prefix(4).reduce(0) { $0 << 8 | Int($1) }
        guard boxSize >= 16, boxSize <= min(4096, data.count) else { return false }
        return stride(from: 16, through: boxSize - 4, by: 4).contains {
            data[$0..<$0 + 4].elementsEqual("tmap".utf8)
        }
    }
}

final class LivePhotoContents: Sendable {
    static let root: URL = {
        let directory = ProcessInfo.processInfo.environment["LUMAVIEW_LIVEPHOTO_SCRATCH_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        return directory.appendingPathComponent("LumaView-LivePhotos", isDirectory: true)
    }()
    let directory: URL
    let still: URL
    let motion: URL
    let hasGainMap: Bool
    private let readMotion: @Sendable () throws -> Data

    fileprivate init(directory: URL, still: URL, motion: URL, hasGainMap: Bool,
                     readMotion: @escaping @Sendable () throws -> Data) {
        self.directory = directory
        self.still = still
        self.motion = motion
        self.hasGainMap = hasGainMap
        self.readMotion = readMotion
    }

    func prepareMotion() throws {
        let data = try readMotion()
        try Task.checkCancellation()
        try data.write(to: motion, options: .atomic)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    static func removeAbandonedDirectories() {
        let manager = FileManager.default
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        guard let directories = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys)) else { return }
        for directory in directories {
            let parts = directory.lastPathComponent.split(separator: "-", maxSplits: 1)
            guard parts.count == 2, let pid = pid_t(parts[0]), pid > 0, UUID(uuidString: String(parts[1])) != nil,
                  let values = try? directory.resourceValues(forKeys: keys), values.isDirectory == true,
                  values.isSymbolicLink == false, kill(pid, 0) == -1, errno == ESRCH else { continue }
            try? manager.removeItem(at: directory)
        }
    }
}

// LIVP uses a single-disk ZIP. The directory gives offsets and exact sizes without extracting
// filenames to the filesystem. Only the chosen pair is read and decompressed.
private struct Archive {
    private typealias Problem = LivePhotoArchive.Problem
    private static let memberLimit = 128 * 1024 * 1024
    private let handle: FileHandle
    private let directoryOffset: UInt64
    private let entries: [Entry]

    struct Entry {
        let name: String
        let flags: Int
        let method: Int
        let checksum: Int
        let packedSize: Int
        let size: Int
        let offset: UInt64

        var extensionName: String { (name as NSString).pathExtension.lowercased() }
        var stem: String { ((name as NSString).lastPathComponent as NSString).deletingPathExtension.lowercased() }
    }

    init(_ url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        self.handle = handle
        let size = try handle.seekToEnd()
        let tailLength = Int(min(size, 65_557))
        let tailStart = size - UInt64(tailLength)
        let tail = try Self.bytes(handle, offset: tailStart, count: tailLength)
        guard tail.count >= 22, let end = stride(from: tail.count - 22, through: 0, by: -1).first(where: {
            tail.little($0, 4) == 0x06054b50 && $0 + 22 + tail.little($0 + 20, 2) == tail.count
        }), tail.little(end + 4, 4) == 0 else { throw Problem.invalidArchive }
        let count = tail.little(end + 10, 2)
        let length = tail.little(end + 12, 4)
        let offset = UInt64(tail.little(end + 16, 4))
        guard count == tail.little(end + 8, 2), count <= 256, length <= 256 * 1024,
              offset + UInt64(length) <= tailStart + UInt64(end) else { throw Problem.invalidArchive }
        directoryOffset = offset
        let listing = try Self.bytes(handle, offset: offset, count: length)
        var cursor = 0
        var entries: [Entry] = []
        for _ in 0..<count {
            guard listing.count - cursor >= 46, listing.little(cursor, 4) == 0x02014b50 else { throw Problem.invalidArchive }
            let nameStart = cursor + 46
            let nameEnd = nameStart + listing.little(cursor + 28, 2)
            let next = nameEnd + listing.little(cursor + 30, 2) + listing.little(cursor + 32, 2)
            guard next <= listing.count, listing.little(cursor + 34, 2) == 0 else { throw Problem.invalidArchive }
            let name = String(decoding: listing[nameStart..<nameEnd], as: UTF8.self)
            let isHidden = name.split(separator: "/").contains { $0 == "__MACOSX" || $0.hasPrefix(".") }
            if !isHidden && !name.hasSuffix("/") {
                entries.append(Entry(name: name, flags: listing.little(cursor + 8, 2),
                    method: listing.little(cursor + 10, 2), checksum: listing.little(cursor + 16, 4),
                    packedSize: listing.little(cursor + 20, 4), size: listing.little(cursor + 24, 4),
                    offset: UInt64(listing.little(cursor + 42, 4))))
            }
            cursor = next
        }
        self.entries = entries
    }

    func pair() throws -> (still: Entry, motion: Entry) {
        let stills = entries.filter { ["jpg", "jpeg", "heic", "heif"].contains($0.extensionName) }
        let movies = entries.filter { ["mp4", "mov", "m4v"].contains($0.extensionName) }
        if stills.count == 1, movies.count == 1 { return (stills[0], movies[0]) }
        let matches = stills.flatMap { still in movies.filter { $0.stem == still.stem }.map { (still, $0) } }
        guard matches.count == 1 else { throw Problem.invalidPair }
        return matches[0]
    }

    func read(_ entry: Entry) throws -> Data {
        try Task.checkCancellation()
        guard entry.size > 0, entry.packedSize > 0, entry.size <= Self.memberLimit,
              entry.packedSize <= Self.memberLimit else { throw Problem.tooLarge }
        guard entry.flags & 0x2041 == 0, entry.offset + 30 <= directoryOffset else { throw Problem.invalidArchive }
        let header = try Self.bytes(handle, offset: entry.offset, count: 30)
        guard header.little(0, 4) == 0x04034b50, header.little(8, 2) == entry.method else { throw Problem.invalidArchive }
        let start = entry.offset + 30 + UInt64(header.little(26, 2) + header.little(28, 2))
        guard start + UInt64(entry.packedSize) <= directoryOffset else { throw Problem.invalidArchive }
        let packed = try Self.bytes(handle, offset: start, count: entry.packedSize)
        try Task.checkCancellation()
        let output: Data
        switch entry.method {
        case 0: output = packed
        case 8: output = try Self.inflate(packed, size: entry.size)
        default: throw Problem.invalidArchive
        }
        guard output.count == entry.size, output.withUnsafeBytes({ buffer in
            Int(crc32(0, buffer.bindMemory(to: UInt8.self).baseAddress, UInt32(buffer.count)))
        }) == entry.checksum else { throw Problem.invalidArchive }
        return output
    }

    private static func bytes(_ handle: FileHandle, offset: UInt64, count: Int) throws -> Data {
        try handle.seek(toOffset: offset)
        let data = try handle.read(upToCount: count) ?? Data()
        guard data.count == count else { throw Problem.invalidArchive }
        return data
    }

    private static func inflate(_ packed: Data, size: Int) throws -> Data {
        var output = Data(count: size)
        var stream = z_stream()
        guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else {
            throw Problem.invalidArchive
        }
        defer { inflateEnd(&stream) }
        let result = packed.withUnsafeBytes { input in
            output.withUnsafeMutableBytes { destination in
                stream.next_in = UnsafeMutablePointer(mutating: input.bindMemory(to: UInt8.self).baseAddress)
                stream.avail_in = UInt32(input.count)
                stream.next_out = destination.bindMemory(to: UInt8.self).baseAddress
                stream.avail_out = UInt32(destination.count)
                return zlib.inflate(&stream, Z_FINISH)
            }
        }
        guard result == Z_STREAM_END, stream.total_out == size, stream.total_in == packed.count else { throw Problem.invalidArchive }
        return output
    }
}

private extension Data {
    func little(_ offset: Int, _ size: Int) -> Int {
        (0..<size).reduce(0) { $0 | Int(self[offset + $1]) << (8 * $1) }
    }
}
