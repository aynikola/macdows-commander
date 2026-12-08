import AppKit
import ImageIO
import PDFKit
import XCTest
@testable import MacdowsCommander

final class PDFAndGIFTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func picture(_ color: CGColor, width: Int = 40, height: Int = 20) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(color)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    private func write(_ name: String, type: String, _ frames: [CGImage]) -> URL {
        let url = folder.appendingPathComponent(name)
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, frames.count, nil)!
        for frame in frames { CGImageDestinationAddImage(destination, frame, nil) }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private let red = CGColor(red: 1, green: 0, blue: 0, alpha: 1)
    private let blue = CGColor(red: 0, green: 0, blue: 1, alpha: 1)

    func testAnimatedGIFKeepsItsFrames() throws {
        let url = write("a.gif", type: "com.compuserve.gif", [picture(red), picture(blue)])
        let decoded = try XCTUnwrap(ImageDecoder.decode(url, maxPixels: 1800))
        let rep = try XCTUnwrap(decoded.image.representations.first as? NSBitmapImageRep)
        XCTAssertEqual(rep.value(forProperty: .frameCount) as? Int, 2)
        XCTAssertEqual(decoded.pixelSize, NSSize(width: 40, height: 20))
    }

    func testMergeKeepsOrderAndNeverOverwrites() throws {
        let wide = write("wide.png", type: "public.png", [picture(red, width: 2000, height: 1000)])
        let tall = write("tall.png", type: "public.png", [picture(blue, width: 100, height: 300)])
        let one = folder.appendingPathComponent("one.pdf"), two = folder.appendingPathComponent("two.pdf")
        XCTAssertEqual(try PDFMerge.merge([wide], to: one), 1)
        XCTAssertEqual(try PDFMerge.merge([tall, one], to: two), 2)
        let merged = try XCTUnwrap(PDFDocument(url: two))
        XCTAssertEqual(merged.pageCount, 2)
        let first = try XCTUnwrap(merged.page(at: 0)).bounds(for: .mediaBox)
        let second = try XCTUnwrap(merged.page(at: 1)).bounds(for: .mediaBox)
        XCTAssertLessThan(first.width, first.height)
        XCTAssertGreaterThan(second.width, second.height)
        XCTAssertLessThanOrEqual(second.width, 842.5)
        XCTAssertThrowsError(try PDFMerge.merge([tall], to: two))
    }
}
