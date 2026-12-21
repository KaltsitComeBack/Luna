import Foundation
import ImageIO
import UniformTypeIdentifiers

extension MetadataReader {
    func image(_ url: URL, file: MediaReport) -> MediaReport {
        var report = file
        if url.pathExtension.lowercased() == "svg" {
            let header = SVGHeader()
            guard let parser = XMLParser(contentsOf: url) else { return report }
            parser.delegate = header
            parser.externalEntityResolvingPolicy = .never
            _ = parser.parse()
            guard let attributes = header.attributes else {
                report.notes.append("无法读取 SVG 图像属性。")
                return report
            }
            report.add("图像", "格式", "SVG")
            if let width = attributes["width"], let height = attributes["height"] {
                report.add("图像", "画布尺寸", "\(width) × \(height)")
            }
            report.add("图像", "viewBox", attributes["viewBox"])
            return report
        }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithURL(url as CFURL, options),
              CGImageSourceGetCount(source) > 0 else {
            report.notes.append("ImageIO 无法读取图像属性。")
            return report
        }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        if let type = CGImageSourceGetType(source) {
            report.add("图像", "格式", UTType(type as String)?.localizedDescription ?? type as String)
            report.raw("ImageIO", "sourceType", type as String)
        }
        let count = CGImageSourceGetCount(source)
        if count > 1 { report.add("图像", "图像数", String(count)) }
        let info = CGImageSourceCopyPropertiesAtIndex(source, index, options) as? [String: Any] ?? [:]
        let tiff = info[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        let exif = info[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        let gps = info[kCGImagePropertyGPSDictionary as String] as? [String: Any] ?? [:]
        if let w = (info[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue,
           let h = (info[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue {
            let orientation = (info[kCGImagePropertyOrientation as String] as? NSNumber)?.intValue ?? 1
            let swap = (5...8).contains(orientation)
            report.dimensions(width: swap ? h : w, height: swap ? w : h, section: "图像")
        }
        report.add("图像", "色彩模型", info[kCGImagePropertyColorModel as String] as? String)
        report.add("图像", "色彩描述文件", info[kCGImagePropertyProfileName as String] as? String)
        if let depth = info[kCGImagePropertyDepth as String] as? NSNumber {
            report.add("图像", "分量位深", "\(depth) bit")
        }
        report.add("拍摄", "拍摄时间", exif["DateTimeOriginal"] as? String)
        report.add("拍摄", "拍摄时区偏移", exif["OffsetTimeOriginal"] as? String)
        report.add("拍摄", "相机品牌", tiff["Make"] as? String)
        report.add("拍摄", "相机型号", tiff["Model"] as? String)
        report.add("拍摄", "镜头", exif["LensModel"] as? String)
        if let values = exif["ISOSpeedRatings"] as? [NSNumber], !values.isEmpty {
            report.add("拍摄", "ISO", values.map(\.stringValue).joined(separator: ", "))
        } else {
            report.add("拍摄", "ISO", MediaReport.text(exif["PhotographicSensitivity"]))
        }
        if let number = exif["FNumber"] as? NSNumber {
            report.add("拍摄", "光圈", "ƒ/\(number.stringValue)")
        }
        if let seconds = (exif["ExposureTime"] as? NSNumber)?.doubleValue, seconds.isFinite, seconds > 0 {
            let reciprocal = 1 / seconds
            let text: String
            if seconds < 1, reciprocal <= 1e7, abs(reciprocal.rounded() - reciprocal) < 0.001 {
                text = "1/\(Int(reciprocal.rounded())) s"
            } else {
                text = String(format: "%.6g s", seconds)
            }
            report.add("拍摄", "曝光时间", text)
        }
        if let focal = exif["FocalLength"] as? NSNumber { report.add("拍摄", "焦距", "\(focal) mm") }
        if let bias = exif["ExposureBiasValue"] as? NSNumber { report.add("拍摄", "曝光补偿", "\(bias) EV") }
        if let lat = gps["Latitude"] as? NSNumber, let lon = gps["Longitude"] as? NSNumber {
            let ns = (gps["LatitudeRef"] as? String) ?? ""
            let ew = (gps["LongitudeRef"] as? String) ?? ""
            report.add("位置", "GPS", "\(lat)° \(ns), \(lon)° \(ew)")
        }
        if let sourceProperties = CGImageSourceCopyProperties(source, options) {
            report.flatten(sourceProperties, group: "ImageIO · 文件")
        }
        report.flatten(info, group: "ImageIO · 主图")
        if let tags = CGImageSourceCopyMetadataAtIndex(source, index, nil) {
            let recursive = [kCGImageMetadataEnumerateRecursively: true] as CFDictionary
            CGImageMetadataEnumerateTagsUsingBlock(tags, nil, recursive) { path, tag in
                guard report.acceptsRawFields else {
                    report.markTruncated()
                    return false
                }
                // Structured values are visited by their individual paths.
                if let value = CGImageMetadataTagCopyValue(tag), let text = MediaReport.text(value) {
                    report.raw("XMP", path as String, text)
                }
                return true
            }
        }
        return report
    }
}

private final class SVGHeader: NSObject, XMLParserDelegate {
    var attributes: [String: String]?

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        if elementName == "svg" { attributes = attributeDict }
        parser.abortParsing()
    }
}
