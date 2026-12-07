import Foundation

struct InspectorField: Identifiable, Encodable, Sendable {
    let id: Int
    let group: String
    let key: String
    let value: String
}

/// Ordered records preserve duplicate tags from different tracks, formats and languages.
struct MediaReport: Encodable, Sendable {
    let path: String
    var resolutionText: String?
    var fileSizeText: String?
    var summary: [InspectorField] = []
    var metadata: [InspectorField] = []
    var notes: [String] = []
    private var rawTextBudget = 1_000_000
    private(set) var truncated = false

    enum CodingKeys: String, CodingKey {
        case path, summary, metadata, notes, truncated
    }

    init(url: URL) { path = url.path }

    mutating func add(_ group: String, _ key: String, _ value: String?) {
        guard let value, !value.isEmpty else { return }
        summary.append(InspectorField(id: summary.count, group: group, key: key, value: String(value.prefix(8192))))
    }

    var acceptsRawFields: Bool { metadata.count < 4096 && rawTextBudget > 0 && !Task.isCancelled }
    mutating func markTruncated() { truncated = true }

    mutating func raw(_ group: String, _ key: String, _ text: String) {
        guard acceptsRawFields else { truncated = true; return }
        let limit = min(8192, rawTextBudget)
        let prefix = text.prefix(limit)
        let value = String(prefix) + (prefix.endIndex == text.endIndex ? "" : "…")
        truncated = truncated || prefix.endIndex != text.endIndex
        let fieldKey = String(key.prefix(1024))
        rawTextBudget -= value.utf8.count + fieldKey.utf8.count
        metadata.append(InspectorField(id: metadata.count, group: group, key: fieldKey, value: value))
    }

    mutating func flatten(_ value: Any, group: String, path: String = "", depth: Int = 0) {
        guard acceptsRawFields, depth < 20 else { truncated = true; return }
        switch value {
        case let dictionary as [String: Any]:
            for key in dictionary.keys.sorted() {
                guard acceptsRawFields else { truncated = true; break }
                if let child = dictionary[key] {
                    flatten(child, group: group, path: path.isEmpty ? key : "\(path).\(key)", depth: depth + 1)
                }
            }
        case let array as [Any]:
            for (index, child) in array.enumerated() {
                guard acceptsRawFields else { truncated = true; break }
                flatten(child, group: group, path: "\(path)[\(index)]", depth: depth + 1)
            }
        default:
            if let value = Self.text(value) { raw(group, path, value) }
        }
    }

    static func text(_ value: Any?) -> String? {
        switch value {
        case let s as String: return s
        case let n as NSNumber:
            // Boolean NSNumbers are singletons. Preserve numeric 1/0 as numbers.
            if n === NSNumber(value: true) { return "true" }
            if n === NSNumber(value: false) { return "false" }
            return n.stringValue
        case let d as Date: return ISO8601DateFormatter().string(from: d)
        case let data as Data: return "二进制数据（\(data.count) 字节）"
        default: return nil
        }
    }

    mutating func dimensions(width: Int, height: Int, section: String) {
        guard width > 0 && height > 0 else { return }
        let size = "\(width) × \(height)"
        if resolutionText == nil { resolutionText = size }
        add(section, "显示尺寸", size)
        var a = width
        var b = height
        while b != 0 { (a, b) = (b, a % b) }
        add(section, "尺寸比例", "\(width / a):\(height / a)")
    }
}
