import Foundation

public enum MediaKind: Equatable, Sendable {
    case image, video, livePhoto
}

public struct MediaFile: Identifiable, Equatable, Sendable {
    public let url: URL
    public let kind: MediaKind
    public var isVideo: Bool { kind == .video }
    public var isLivePhoto: Bool { kind == .livePhoto }
    public var id: URL { url }

    init(url: URL, kind: MediaKind) {
        self.kind = kind
        self.url = url.standardizedFileURL
    }
}

public enum FolderError: LocalizedError {
    case unsupported, invalidName
    public var errorDescription: String? {
        switch self {
        case .unsupported: return "请选择图片、视频或包含媒体的文件夹。"
        case .invalidName: return "请输入有效的文件名，不能包含 / 或控制字符。"
        }
    }
}

public enum MediaFolder {
    static func contents(of folder: URL, classify: (String) -> MediaKind?) throws -> [MediaFile] {
        let fs = FileManager.default
        // Enumerate one level only. Request the regular-file bit with the directory
        // entries so network volumes can supply it in the same listing.
        var failure: Error?
        guard let cursor = fs.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                         options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants, .skipsPackageDescendants],
                                         errorHandler: { _, error in
                                             failure = error
                                             return false
                                         }) else { throw CocoaError(.fileReadUnknown) }
        // Extract each name once. URL path decoding in the comparator otherwise
        // repeats for both operands on every comparison.
        var files: [(name: String, file: MediaFile)] = []
        var known = [String: MediaKind]()
        var unsupported = Set<String>()
        for case let url as URL in cursor {
            try Task.checkCancellation()
            let ext = url.pathExtension.lowercased()
            guard !ext.isEmpty, !unsupported.contains(ext) else { continue }
            guard let kind = known[ext] ?? classify(ext) else {
                unsupported.insert(ext)
                continue
            }
            known[ext] = kind
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            let file = MediaFile(url: url, kind: kind)
            files.append((file.url.lastPathComponent, file))
        }
        if let failure { throw failure }
        try Task.checkCancellation()
        files.sort {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.name < $1.name : order == .orderedAscending
        }
        return files.map(\.file)
    }

    public static func renamedURL(for source: URL, stem: String) throws -> URL {
        guard !stem.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              stem != ".", stem != "..", !stem.contains("/"),
              stem.rangeOfCharacter(from: .controlCharacters) == nil else { throw FolderError.invalidName }
        let name = source.pathExtension.isEmpty ? stem : stem + "." + source.pathExtension
        return source.deletingLastPathComponent().appendingPathComponent(name, isDirectory: false)
    }
}
