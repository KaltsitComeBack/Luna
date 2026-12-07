import Foundation
import UniformTypeIdentifiers

actor MetadataReader {
    static let shared = MetadataReader()

    func file(_ url: URL) -> MediaReport {
        var report = MediaReport(url: url)
        report.add("文件", "名称", url.lastPathComponent)
        report.add("文件", "位置", url.path)
        do {
            let freshURL = URL(fileURLWithPath: url.path, isDirectory: false)
            let info = try freshURL.resourceValues(forKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey, .contentTypeKey])
            if let bytes = info.fileSize {
                report.fileSizeText = ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
                report.add("文件", "大小", report.fileSizeText)
                report.raw("File", "sizeBytes", String(bytes))
            }
            report.add("文件", "创建时间", MediaReport.text(info.creationDate))
            report.add("文件", "修改时间", MediaReport.text(info.contentModificationDate))
            report.add("文件", "系统文件类型", info.contentType?.localizedDescription)
            if let uti = info.contentType?.identifier { report.raw("File", "contentType", uti) }
        } catch {
            report.notes.append(error.localizedDescription)
        }
        return report
    }
}
