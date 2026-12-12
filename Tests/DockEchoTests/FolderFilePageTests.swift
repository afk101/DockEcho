import AppKit
import PDFKit
import XCTest
@testable import DockEcho

extension FolderPreviewTests {
    func sampleImage(_ url: URL, red: Bool) throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(red: red ? 1 : 0, green: 0, blue: red ? 0 : 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
    }

    func samplePDF(_ url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 240, height: 320)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for value in [CGFloat(0), 1] {
            context.beginPDFPage(nil)
            context.setFillColor(red: 0, green: 1 - value, blue: value, alpha: 1)
            context.fill(box)
            context.endPDFPage()
        }
        context.closePDF()
    }

    func testNativeImageAndPDFRenderingRespectsSelectionPageAndBounds() throws {
        let root = try makePreviewFolder()
        let a = root.appendingPathComponent("1.png"), b = root.appendingPathComponent("2.png")
        let pdf = root.appendingPathComponent("3.pdf")
        try sampleImage(a, red: true)
        try sampleImage(b, red: false)
        try samplePDF(pdf)
        func pixel(_ url: URL, _ page: Int = 1) throws -> NSColor {
            let file = try XCTUnwrap(FolderLocalFile(listed: url))
            let result = try XCTUnwrap(FolderFilePage.render(file, page: page))
            XCTAssertEqual(result.pageCount, url == pdf ? 2 : 1)
            XCTAssertLessThanOrEqual(max(result.image.width, result.image.height), FolderFileLimits.renderedEdge)
            let rep = NSBitmapImageRep(cgImage: result.image)
            if url == pdf {
                let corner = try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 10, y: rep.pixelsHigh / 10)?.usingColorSpace(.deviceRGB))
                XCTAssertLessThan(corner.redComponent, 0.1, "the printed crop box must fill its bitmap, not float in extra white margins")
            }
            return try XCTUnwrap(rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.deviceRGB))
        }
        XCTAssertGreaterThan(try pixel(a).redComponent, 0.9)
        XCTAssertGreaterThan(try pixel(b).blueComponent, 0.9)
        XCTAssertGreaterThan(try pixel(pdf).greenComponent, 0.9)
        XCTAssertGreaterThan(try pixel(pdf, 2).blueComponent, 0.9)
        let file = try XCTUnwrap(FolderLocalFile(listed: pdf))
        XCTAssertNil(FolderFilePage.render(file, page: 3))
        XCTAssertNil(FolderFilePage.render(file, page: 0))
    }

    func testRotationUsesTheCroppedPageInLandscape() throws {
        let url = try makePreviewFolder().appendingPathComponent("横向.pdf")
        try samplePDF(url)
        let document = try XCTUnwrap(PDFDocument(url: url))
        let first = try XCTUnwrap(document.page(at: 0))
        first.rotation = 90
        first.setBounds(CGRect(x: 20, y: 30, width: 120, height: 240), for: .cropBox)
        try XCTUnwrap(document.dataRepresentation()).write(to: url, options: .atomic)
        let file = try XCTUnwrap(FolderLocalFile(listed: url))
        let image = try XCTUnwrap(FolderFilePage.render(file, page: 1)?.image)
        XCTAssertEqual(image.width, image.height * 2)
        let rep = NSBitmapImageRep(cgImage: image)
        let color = try XCTUnwrap(rep.colorAt(x: 20, y: 20)?.usingColorSpace(.deviceRGB))
        XCTAssertLessThan(color.redComponent, 0.1)
        XCTAssertGreaterThan(color.greenComponent, 0.9)
    }

    func testInvalidOrDisguisedDataHasNoPreview() throws {
        let folder = try makePreviewFolder()
        let photo = folder.appendingPathComponent("invalid.png")
        let pdf = folder.appendingPathComponent("invalid.pdf")
        for url in [photo, pdf] {
            try Data("not a file".utf8).write(to: url)
            XCTAssertNil(FolderFilePage.render(try XCTUnwrap(FolderLocalFile(listed: url)), page: 1))
        }
        try samplePDF(photo)
        try sampleImage(pdf, red: false)
        for url in [photo, pdf] {
            XCTAssertNil(FolderFilePage.render(try XCTUnwrap(FolderLocalFile(listed: url)), page: 1))
        }
    }
}
