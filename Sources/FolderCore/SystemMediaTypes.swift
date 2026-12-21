import Foundation
import UniformTypeIdentifiers

private func mediaKind(for ext: String) -> MediaKind? {
    if ext == "svg" { return .image }
    if ext == "livp" { return .livePhoto }
    if ["avi", "flv", "wmv"].contains(ext) { return .video }
    guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return nil }
    if type.conforms(to: .movie) || type.conforms(to: .video) { return .video }
    if type.conforms(to: .image) { return .image }
    return nil
}

public extension MediaFile {
    init?(url: URL) {
        guard let kind = mediaKind(for: url.pathExtension.lowercased()) else { return nil }
        self.init(url: url, kind: kind)
    }
}

public extension MediaFolder {
    static func contents(of folder: URL) throws -> [MediaFile] {
        try contents(of: folder, classify: mediaKind(for:))
    }
}
