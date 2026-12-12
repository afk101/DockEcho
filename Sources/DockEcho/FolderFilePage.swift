import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Decode one immutable snapshot, never a URL. PDFs are pixels, not actionable links or forms.
struct FolderFilePage {
    private typealias C = FolderFileLimits
    let image: CGImage
    let pageCount: Int

    static func render(_ file: FolderLocalFile, page: Int) -> Self? {
        guard page > 0, let data = try? file.read(), !Task.isCancelled else { return nil }
        let result: Self?
        if file.url.pathExtension.lowercased() == "pdf" {
            result = pdf(data, page: page)
        } else {
            result = page == 1 ? photo(data) : nil
        }
        guard !Task.isCancelled, file.isCurrent else { return nil }
        return result
    }

    private static func photo(_ data: Data) -> Self? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source), let format = UTType(type as String),
              format.conforms(to: .image), let ext = format.preferredFilenameExtension, C.extensions.contains(ext)
        else { return nil }
        let primary = CGImageSourceGetPrimaryImageIndex(source)
        guard let metadata = CGImageSourceCopyPropertiesAtIndex(source, primary, nil) as? [CFString: Any],
              let width = metadata[kCGImagePropertyPixelWidth] as? Int,
              let height = metadata[kCGImagePropertyPixelHeight] as? Int,
              height > 0, width > 0, width <= C.maximumPixels / height else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: C.renderedEdge
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, primary, options as CFDictionary),
              CGImageSourceGetStatusAtIndex(source, primary) == .statusComplete else { return nil }
        return Self(image: image, pageCount: 1)
    }

    private static func pdf(_ data: Data, page index: Int) -> Self? {
        guard data.starts(with: "%PDF-".utf8), let provider = CGDataProvider(data: data as CFData),
              let document = CGPDFDocument(provider),
              document.isUnlocked, index <= document.numberOfPages,
              let page = document.page(at: index) else { return nil }
        let box = page.getBoxRect(.cropBox)
        guard box.width.isFinite, box.height.isFinite, box.width > 0, box.height > 0 else { return nil }
        let rotated = page.rotationAngle % 180 != 0
        let longest = max(box.width, box.height)
        let width = max(1, Int((rotated ? box.height : box.width) / longest * CGFloat(C.renderedEdge)))
        let height = max(1, Int((rotated ? box.width : box.height) / longest * CGFloat(C.renderedEdge)))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.concatenate(page.getDrawingTransform(.cropBox, rect: bounds, rotate: 0, preserveAspectRatio: true))
        context.drawPDFPage(page)
        guard let image = context.makeImage() else { return nil }
        return Self(image: image, pageCount: document.numberOfPages)
    }
}
