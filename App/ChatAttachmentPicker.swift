import Foundation
import ImageIO
import UniformTypeIdentifiers

extension ChatAttachment {
    static func importing(_ url: URL, name override: String? = nil, isPhoto: Bool = false, typeHint: UTType? = nil) throws -> Self {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .contentTypeKey])
        guard values.isRegularFile == true, let size = values.fileSize, size > 0 else { throw ImportIssue.unreadable }
        let name = String((override ?? url.lastPathComponent).prefix(160))
        let type = typeHint ?? values.contentType ?? UTType(filenameExtension: url.pathExtension)

        let isSVG = type?.conforms(to: .svg) == true || url.pathExtension.lowercased() == "svg"
        if !isSVG && (isPhoto || type?.conforms(to: .image) == true) {
            guard size <= 30 * 1024 * 1024 else { throw ImportIssue.tooLarge }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600,
                kCGImageSourceShouldCache: false
            ]
            let encoded = NSMutableData()
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                  let destination = CGImageDestinationCreateWithData(encoded as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else {
                throw ImportIssue.unreadable
            }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
            guard CGImageDestinationFinalize(destination), encoded.length <= maxFileBytes else { throw ImportIssue.unreadable }
            return Self(name: name, kind: .image, data: encoded as Data)
        }

        let isPDF = type?.conforms(to: .pdf) == true
        let looksTextual = isSVG || type?.conforms(to: .text) == true || type?.conforms(to: .json) == true
        guard isPDF || looksTextual else { throw ImportIssue.unsupported }
        let limit = isPDF ? maxFileBytes : maxTextBytes
        guard size <= limit else { throw ImportIssue.tooLarge }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: limit + 1), !data.isEmpty else { throw ImportIssue.unreadable }
        guard data.count <= limit else { throw ImportIssue.tooLarge }
        if !isPDF, String(data: data, encoding: .utf8) == nil { throw ImportIssue.unsupported }
        return Self(name: name, kind: isPDF ? .pdf : .text, data: data)
    }

    private enum ImportIssue: LocalizedError {
        case unreadable, tooLarge, unsupported

        var errorDescription: String? {
            switch self {
            case .unreadable: return "Не удалось открыть вложение.".igpt
            case .tooLarge: return "Файл слишком большой. Лимит PDF — 5 МБ, текста — 128 КБ, оригинала фото — 30 МБ.".igpt
            case .unsupported: return "Поддерживаются изображения, PDF и текстовые файлы UTF-8.".igpt
            }
        }
    }
}
