import AVFoundation
import CoreGraphics
import Foundation
import ImageIO

/// Turns a video into an animated GIF or into still pictures.
public enum VideoExport {
    public enum Failure: Error { case noPicture, cannotWrite }

    private static func generator(_ asset: AVAsset, maxWidth: CGFloat?) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
        if let maxWidth { generator.maximumSize = CGSize(width: maxWidth, height: maxWidth * 4) }
        return generator
    }

    public static func duration(of url: URL) async -> Double {
        let time = (try? await AVURLAsset(url: url).load(.duration)) ?? .zero
        return time.seconds.isFinite ? time.seconds : 0
    }

    private static func png(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { throw Failure.cannotWrite }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw Failure.cannotWrite }
    }

    /// One frame as a PNG.
    public static func snapshot(of url: URL, at seconds: Double, to output: URL) async throws {
        let image = try await generator(AVURLAsset(url: url), maxWidth: nil).image(at: CMTime(seconds: max(0, seconds), preferredTimescale: 600)).image
        try png(image, to: output)
    }

    /// A PNG every `interval` seconds, into `folder`. Returns how many were written.
    @discardableResult
    public static func frames(of url: URL, every interval: Double, into folder: URL, progress: @escaping (Double) -> Void = { _ in }) async throws -> Int {
        let length = await duration(of: url)
        guard length > 0, interval > 0 else { throw Failure.noPicture }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = generator(AVURLAsset(url: url), maxWidth: nil)
        let count = max(1, Int((length / interval).rounded(.up)))
        let stem = url.deletingPathExtension().lastPathComponent
        for index in 0..<count {
            try Task.checkCancellation()
            let time = CMTime(seconds: Double(index) * interval, preferredTimescale: 600)
            let image = try await source.image(at: time).image
            try png(image, to: folder.appendingPathComponent(String(format: "%@-%04d.png", stem, index + 1)))
            progress(Double(index + 1) / Double(count))
        }
        return count
    }

    /// An endlessly looping GIF of `length` seconds from `start`.
    public static func gif(of url: URL, from start: Double, length: Double, fps: Double, maxWidth: CGFloat, to output: URL,
                           progress: @escaping (Double) -> Void = { _ in }) async throws {
        let total = await duration(of: url)
        let span = min(length, total - start)
        guard span > 0, fps > 0 else { throw Failure.noPicture }
        let count = max(1, Int((span * fps).rounded()))
        let source = generator(AVURLAsset(url: url), maxWidth: maxWidth)
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, "com.compuserve.gif" as CFString, count, nil) else { throw Failure.cannotWrite }
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frame = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / fps, kCGImagePropertyGIFUnclampedDelayTime: 1 / fps]] as CFDictionary
        for index in 0..<count {
            try Task.checkCancellation()
            let time = CMTime(seconds: start + Double(index) / fps, preferredTimescale: 600)
            CGImageDestinationAddImage(destination, try await source.image(at: time).image, frame)
            progress(Double(index + 1) / Double(count))
        }
        guard CGImageDestinationFinalize(destination) else { throw Failure.cannotWrite }
    }
}
