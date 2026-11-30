import AVFoundation
import CoreGraphics
import ImageIO
import XCTest
@testable import MacdowsCore

final class PhotoDocumentTests: XCTestCase {
    private func solid(_ width: Int, _ height: Int, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    /// RGBA at a point measured from the top left.
    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> [Int] {
        let context = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1))!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let data = context.data!.assumingMemoryBound(to: UInt8.self)
        return (0..<4).map { Int(data[$0]) }
    }

    private func twoLayers() -> PhotoDocument {
        var picture = PhotoDocument(image: solid(100, 80, 1, 0, 0), name: "red")
        var top = PhotoLayer(name: "blue", image: solid(20, 20, 0, 0, 1), origin: CGPoint(x: 10, y: 5))
        top.scaleX = 2
        top.scaleY = 2
        picture.layers.append(top)
        return picture
    }

    func testLayersLandWhereTheyAreAndHideAndFade() throws {
        var picture = twoLayers()
        var flat = try XCTUnwrap(picture.composite())
        XCTAssertEqual(pixel(flat, 11, 6), [0, 0, 255, 255])
        XCTAssertEqual(pixel(flat, 49, 44), [0, 0, 255, 255])
        XCTAssertEqual(pixel(flat, 55, 60), [255, 0, 0, 255])
        XCTAssertEqual(picture.layer(at: CGPoint(x: 11, y: 6)), 1)
        picture.layers[1].opacity = 0.5
        flat = try XCTUnwrap(picture.composite())
        XCTAssertEqual(Double(pixel(flat, 20, 20)[0]), 127, accuracy: 3)
        picture.layers[1].isVisible = false
        XCTAssertEqual(pixel(try XCTUnwrap(picture.composite()), 20, 20), [255, 0, 0, 255])
    }

    func testEraserAndBrushTouchOnlyTheirLayer() throws {
        var picture = twoLayers()
        picture.stroke([CGPoint(x: 30, y: 25)], radius: 6, color: nil, layer: 1)
        XCTAssertEqual(pixel(try XCTUnwrap(picture.composite()), 30, 25), [255, 0, 0, 255], "the layer below shows through")
        XCTAssertEqual(pixel(try XCTUnwrap(picture.composite()), 14, 9), [0, 0, 255, 255])
        picture.stroke([CGPoint(x: 70, y: 70), CGPoint(x: 90, y: 70)], radius: 4, color: CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1), layer: 0)
        XCTAssertEqual(pixel(try XCTUnwrap(picture.composite()), 80, 70), [0, 255, 0, 255])
    }

    func testSelectionDeletesKeepsAndCopies() throws {
        let area = CGPath(rect: CGRect(x: 0, y: 0, width: 40, height: 40), transform: nil)
        var picture = PhotoDocument(image: solid(100, 80, 1, 0, 0), name: "red")
        picture.erase(area, inside: true, layer: 0)
        XCTAssertEqual(pixel(picture.layers[0].image, 5, 5)[3], 0)
        XCTAssertEqual(pixel(picture.layers[0].image, 50, 50)[3], 255)
        picture = PhotoDocument(image: solid(100, 80, 1, 0, 0), name: "red")
        picture.erase(area, inside: false, layer: 0)
        XCTAssertEqual(pixel(picture.layers[0].image, 5, 5)[3], 255)
        XCTAssertEqual(pixel(picture.layers[0].image, 50, 50)[3], 0)
        picture = PhotoDocument(image: solid(100, 80, 1, 0, 0), name: "red")
        picture.copySelection(area, layer: 0)
        XCTAssertEqual(picture.layers.count, 2)
        XCTAssertEqual(pixel(picture.layers[1].image, 50, 50)[3], 0)
        XCTAssertEqual(pixel(picture.layers[0].image, 50, 50)[3], 255)
    }

    func testMagicEraserStopsAtAnotherColor() throws {
        var picture = PhotoDocument(image: solid(100, 80, 1, 0, 0), name: "red")
        picture.stroke([CGPoint(x: 50, y: 0), CGPoint(x: 50, y: 80)], radius: 5, color: CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1), layer: 0)
        picture.magicErase(at: CGPoint(x: 10, y: 10), tolerance: 20, layer: 0)
        XCTAssertEqual(pixel(picture.layers[0].image, 10, 70)[3], 0)
        XCTAssertEqual(pixel(picture.layers[0].image, 50, 40)[3], 255)
        XCTAssertEqual(pixel(picture.layers[0].image, 90, 40)[3], 255, "the other side of the line stays")
    }

    func testCropResizeAndRatios() throws {
        var picture = twoLayers()
        picture.crop(to: CGRect(x: 10, y: 5, width: 50, height: 50))
        XCTAssertEqual([picture.width, picture.height], [50, 50])
        XCTAssertEqual(pixel(try XCTUnwrap(picture.composite()), 1, 1), [0, 0, 255, 255])
        picture.resize(width: 100, height: 100)
        XCTAssertEqual(pixel(try XCTUnwrap(picture.composite()), 70, 70), [0, 0, 255, 255])
        XCTAssertEqual(pixel(try XCTUnwrap(picture.composite()), 90, 90), [255, 0, 0, 255])
        let square = PhotoDocument(width: 200, height: 100).centered(ratio: 1)
        XCTAssertEqual(square, CGRect(x: 50, y: 0, width: 100, height: 100))
        XCTAssertEqual(PhotoDocument(width: 100, height: 200).centered(ratio: 2), CGRect(x: 0, y: 75, width: 100, height: 50))
    }

    func testTextLayerHasAnOutlineAndCanBeRestyled() throws {
        var block = TextBlock(text: "I", fontName: "Helvetica-Bold", fontSize: 80, color: CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1), x: 40, y: 10)
        func count(_ image: CGImage, _ wanted: [Int]) -> Int {
            var found = 0
            for y in stride(from: 0, to: image.height, by: 2) { for x in stride(from: 0, to: image.width, by: 2) where pixel(image, x, y) == wanted { found += 1 } }
            return found
        }
        let plain = try XCTUnwrap(PhotoDocument.textLayer(block))
        XCTAssertGreaterThan(count(plain.image, [255, 255, 255, 255]), 0)
        XCTAssertEqual(count(plain.image, [255, 0, 0, 255]), 0)
        block.outlineWidth = 5
        block.outlineColor = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)
        var picture = PhotoDocument(width: 200, height: 120, layers: [plain])
        picture.setText(block, layer: 0)
        XCTAssertGreaterThan(count(picture.layers[0].image, [255, 0, 0, 255]), 0, "the outline is drawn")
        XCTAssertGreaterThan(count(picture.layers[0].image, [255, 255, 255, 255]), 0, "and does not cover the letter")
        XCTAssertEqual(picture.layers[0].id, plain.id)
        picture.stroke([CGPoint(x: 5, y: 5)], radius: 2, color: nil, layer: 0)
        XCTAssertNil(picture.layers[0].text, "erased text is a picture from then on")
    }

    func testGifIsWritten() throws {
        let data = try XCTUnwrap(ImageOps.encode(solid(8, 8, 1, 0, 0), as: .gif))
        XCTAssertEqual(String(decoding: data.prefix(3), as: UTF8.self), "GIF")
    }

    private func video(_ url: URL, seconds: Int) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 48])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 48])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<(seconds * 10) {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, 64, 48, kCVPixelFormatType_32BGRA, nil, &buffer)
            CVPixelBufferLockBaseAddress(buffer!, [])
            memset(CVPixelBufferGetBaseAddress(buffer!), Int32(frame * 8 % 255), CVPixelBufferGetDataSize(buffer!))
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: CMTimeValue(seconds * 10), timescale: 10))
        await writer.finishWriting()
    }

    func testVideoBecomesAGifAndAPicturePerSecond() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("video-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let film = folder.appendingPathComponent("film.mp4")
        try await video(film, seconds: 3)
        let gif = folder.appendingPathComponent("film.gif")
        try await VideoExport.gif(of: film, from: 1, length: 5, fps: 4, maxWidth: 32, to: gif)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(gif as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetCount(source), 8, "two seconds are left after the start, four frames each")
        XCTAssertEqual(CGImageSourceCreateImageAtIndex(source, 0, nil)?.width, 32)
        let frames = folder.appendingPathComponent("frames")
        let count = try await VideoExport.frames(of: film, every: 1, into: frames)
        XCTAssertEqual(count, 3)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: frames.path).sorted(), ["film-0001.png", "film-0002.png", "film-0003.png"])
        let still = folder.appendingPathComponent("still.png")
        try await VideoExport.snapshot(of: film, at: 1.5, to: still)
        XCTAssertEqual(ImageOps.load(still)?.width, 64)
    }
}
