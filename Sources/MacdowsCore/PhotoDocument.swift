import CoreGraphics
import CoreImage
import Foundation
import Vision

/// One layer of a Photo Magic picture. Positions are in canvas pixels, measured from the top left.
public struct PhotoLayer {
    public let id: UUID
    public var name: String
    public var image: CGImage
    public var origin: CGPoint
    public var scaleX: CGFloat = 1
    public var scaleY: CGFloat = 1
    public var opacity: CGFloat = 1
    public var isVisible = true
    /// Set while the layer is still editable text. Painting or erasing turns it into a plain picture.
    public var text: TextBlock?

    public init(name: String, image: CGImage, origin: CGPoint = .zero) {
        id = UUID()
        self.name = name
        self.image = image
        self.origin = origin
    }

    public var frame: CGRect {
        CGRect(x: origin.x, y: origin.y, width: CGFloat(image.width) * scaleX, height: CGFloat(image.height) * scaleY)
    }

    /// Canvas coordinates to the layer's own bitmap, whose y runs upward.
    var canvasToBitmap: CGAffineTransform {
        CGAffineTransform(a: 1 / scaleX, b: 0, c: 0, d: -1 / scaleY, tx: -origin.x / scaleX, ty: CGFloat(image.height) + origin.y / scaleY)
    }

    /// The pixel of the layer under a canvas point, from the layer's top left. Nil outside it.
    public func pixel(at point: CGPoint) -> (x: Int, y: Int)? {
        guard frame.contains(point) else { return nil }
        let x = Int((point.x - origin.x) / scaleX), y = Int((point.y - origin.y) / scaleY)
        guard x >= 0, y >= 0, x < image.width, y < image.height else { return nil }
        return (x, y)
    }
}

public enum PhotoError: Error {
    case noSubject
    case unavailable
    case tooLarge
}

/// A picture made of layers, bottom one first. It is a value, so an undo step is just an older copy.
public struct PhotoDocument {
    public var width: Int
    public var height: Int
    public var layers: [PhotoLayer]

    public init(width: Int, height: Int, layers: [PhotoLayer] = []) {
        self.width = width
        self.height = height
        self.layers = layers
    }

    public init(image: CGImage, name: String) {
        self.init(width: image.width, height: image.height, layers: [PhotoLayer(name: name, image: image)])
    }

    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private static func context(width: Int, height: Int) -> CGContext? {
        guard width > 0, height > 0, width <= ImageOps.maxSide, height <= ImageOps.maxSide, width * height <= 200_000_000 else { return nil }
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.interpolationQuality = .high
        return context
    }

    /// Every visible layer on top of the one below it.
    public func composite() -> CGImage? {
        guard let context = Self.context(width: width, height: height) else { return nil }
        for layer in layers where layer.isVisible {
            let frame = layer.frame
            context.setAlpha(layer.opacity)
            context.draw(layer.image, in: CGRect(x: frame.minX, y: CGFloat(height) - frame.maxY, width: frame.width, height: frame.height))
        }
        return context.makeImage()
    }

    // MARK: Adding

    /// A picture dropped onto this one: shrunk if needed so that all of it can be grabbed, and put in the middle.
    public func placed(_ image: CGImage, name: String) -> PhotoLayer {
        var layer = PhotoLayer(name: name, image: image)
        let scale = min(1, CGFloat(width) * 0.9 / CGFloat(image.width), CGFloat(height) * 0.9 / CGFloat(image.height))
        layer.scaleX = scale
        layer.scaleY = scale
        layer.origin = CGPoint(x: ((CGFloat(width) - layer.frame.width) / 2).rounded(), y: ((CGFloat(height) - layer.frame.height) / 2).rounded())
        return layer
    }

    /// The room around the letters that outline and shadow need.
    private static func margin(of block: TextBlock) -> CGFloat {
        var margin = block.outlineWidth + block.fontSize * 0.25
        if block.hasShadow { margin += block.shadowBlur * 2 + max(abs(block.shadowX), abs(block.shadowY)) }
        return margin.rounded(.up)
    }

    /// `block.x` and `block.y` say where the letters start on the canvas.
    public static func textLayer(_ block: TextBlock) -> PhotoLayer? {
        let margin = margin(of: block)
        let bounds = ImageOps.bounds(of: block)
        let width = Int((max(1, bounds.width) + margin * 2).rounded(.up)), height = Int((bounds.height + margin * 2).rounded(.up))
        guard let context = context(width: width, height: height) else { return nil }
        var inside = block
        inside.x = margin
        inside.y = margin
        ImageOps.draw(inside, in: context, canvasHeight: CGFloat(height))
        guard let image = context.makeImage() else { return nil }
        let name = block.text.split(separator: "\n").first.map { String($0.prefix(24)) } ?? "Text"
        var layer = PhotoLayer(name: name, image: image, origin: CGPoint(x: block.x - margin, y: block.y - margin))
        layer.text = block
        return layer
    }

    /// Re-renders a text layer after its words or style changed, keeping where it is and how much it is scaled.
    public mutating func setText(_ block: TextBlock, layer index: Int) {
        guard layers.indices.contains(index), let old = layers[index].text, var new = Self.textLayer(block) else { return }
        let shift = Self.margin(of: old) - Self.margin(of: block)
        new = PhotoLayer(keeping: layers[index], image: new.image, name: new.name)
        new.origin.x += shift * new.scaleX
        new.origin.y += shift * new.scaleY
        new.text = block
        layers[index] = new
    }

    // MARK: Changing pixels

    private mutating func redraw(_ index: Int, _ body: (CGContext, PhotoLayer) -> Void) {
        guard layers.indices.contains(index) else { return }
        let layer = layers[index]
        guard let context = Self.context(width: layer.image.width, height: layer.image.height) else { return }
        context.draw(layer.image, in: CGRect(x: 0, y: 0, width: layer.image.width, height: layer.image.height))
        context.saveGState()
        context.concatenate(layer.canvasToBitmap)
        body(context, layer)
        context.restoreGState()
        guard let image = context.makeImage() else { return }
        layers[index].image = image
        layers[index].text = nil
    }

    /// A brush stroke through canvas points. `color` nil erases.
    public mutating func stroke(_ points: [CGPoint], radius: CGFloat, color: CGColor?, layer index: Int) {
        guard let first = points.first, radius > 0 else { return }
        redraw(index) { context, _ in
            if let color { context.setStrokeColor(color) } else { context.setBlendMode(.clear) }
            context.setLineWidth(radius * 2)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.move(to: first)
            for point in points.count > 1 ? Array(points.dropFirst()) : [first] { context.addLine(to: point) }
            context.strokePath()
        }
    }

    /// Makes the selected area of a layer transparent, or with `inside` false everything else.
    public mutating func erase(_ selection: CGPath, inside: Bool, layer index: Int) {
        redraw(index) { context, layer in
            context.setBlendMode(.clear)
            context.setFillColor(CGColor(gray: 0, alpha: 1))
            context.addPath(selection)
            if !inside { context.addRect(layer.frame.union(selection.boundingBox).insetBy(dx: -10, dy: -10)) }
            context.fillPath(using: .evenOdd)
        }
    }

    /// The selected part of a layer as a new layer above it.
    public mutating func copySelection(_ selection: CGPath, layer index: Int) {
        guard layers.indices.contains(index) else { return }
        var copy = PhotoDocument(width: width, height: height, layers: [layers[index]])
        copy.erase(selection, inside: false, layer: 0)
        layers.insert(PhotoLayer(keeping: layers[index], image: copy.layers[0].image, name: layers[index].name + " +", newID: true), at: index + 1)
    }

    /// Erases the area of one color around a point, like a magic wand. `tolerance` runs from 0 to 255.
    public mutating func magicErase(at point: CGPoint, tolerance: Int, layer index: Int) {
        guard layers.indices.contains(index), let seed = layers[index].pixel(at: point) else { return }
        let image = layers[index].image
        let width = image.width, height = image.height
        guard let context = Self.context(width: width, height: height), let base = context.data else { return }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let stride = context.bytesPerRow
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        let start = seed.y * stride + seed.x * 4
        guard pixels[start + 3] > 0 else { return }
        let wanted = (Int(pixels[start]), Int(pixels[start + 1]), Int(pixels[start + 2]), Int(pixels[start + 3]))
        var seen = [Bool](repeating: false, count: width * height)
        var open = [seed.y * width + seed.x]
        seen[open[0]] = true
        while let next = open.popLast() {
            let x = next % width, y = next / width
            let offset = y * stride + x * 4
            guard abs(Int(pixels[offset]) - wanted.0) <= tolerance, abs(Int(pixels[offset + 1]) - wanted.1) <= tolerance,
                  abs(Int(pixels[offset + 2]) - wanted.2) <= tolerance, abs(Int(pixels[offset + 3]) - wanted.3) <= tolerance else { continue }
            for channel in 0..<4 { pixels[offset + channel] = 0 }
            for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && ny >= 0 && nx < width && ny < height {
                let position = ny * width + nx
                if !seen[position] {
                    seen[position] = true
                    open.append(position)
                }
            }
        }
        guard let result = context.makeImage() else { return }
        layers[index].image = result
        layers[index].text = nil
    }

    /// Keeps only the subject of a layer, found by the system's own recognition. Needs macOS 14.
    public static func subject(of image: CGImage) throws -> CGImage {
        guard #available(macOS 14.0, *) else { throw PhotoError.unavailable }
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        try handler.perform([request])
        guard let found = request.results?.first, !found.allInstances.isEmpty else { throw PhotoError.noSubject }
        let buffer = try found.generateMaskedImage(ofInstances: found.allInstances, from: handler, croppedToInstancesExtent: false)
        let picture = CIImage(cvPixelBuffer: buffer)
        guard let result = CIContext().createCGImage(picture, from: picture.extent, format: .RGBA8, colorSpace: sRGB) else { throw PhotoError.noSubject }
        return result
    }

    // MARK: Canvas

    /// `rect` is cut down to the canvas. Layers keep their pixels and move with the new top left.
    public mutating func crop(to rect: CGRect) {
        let area = rect.integral.intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard area.width >= 1, area.height >= 1 else { return }
        for index in layers.indices {
            layers[index].origin.x -= area.minX
            layers[index].origin.y -= area.minY
            layers[index].text?.x -= area.minX
            layers[index].text?.y -= area.minY
        }
        width = Int(area.width)
        height = Int(area.height)
    }

    public mutating func resize(width newWidth: Int, height newHeight: Int) {
        guard newWidth >= 1, newHeight >= 1, newWidth <= ImageOps.maxSide, newHeight <= ImageOps.maxSide, newWidth * newHeight <= 200_000_000 else { return }
        let x = CGFloat(newWidth) / CGFloat(width), y = CGFloat(newHeight) / CGFloat(height)
        for index in layers.indices {
            layers[index].origin.x *= x
            layers[index].origin.y *= y
            layers[index].scaleX *= x
            layers[index].scaleY *= y
            layers[index].text = nil
        }
        width = newWidth
        height = newHeight
    }

    /// The largest rectangle of a shape that fits the canvas, in the middle. `ratio` is width over height.
    public func centered(ratio: CGFloat) -> CGRect {
        var size = CGSize(width: CGFloat(width), height: (CGFloat(width) / ratio).rounded())
        if size.height > CGFloat(height) { size = CGSize(width: (CGFloat(height) * ratio).rounded(), height: CGFloat(height)) }
        return CGRect(x: ((CGFloat(width) - size.width) / 2).rounded(), y: ((CGFloat(height) - size.height) / 2).rounded(), width: size.width, height: size.height)
    }

    // MARK: Looking

    private static func sample(_ image: CGImage, x: Int, y: Int) -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8)? {
        guard let part = image.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)), let context = context(width: 1, height: 1), let data = context.data else { return nil }
        context.draw(part, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        return (bytes[0], bytes[1], bytes[2], bytes[3])
    }

    /// The topmost visible layer that is not see-through at a point.
    public func layer(at point: CGPoint) -> Int? {
        for index in layers.indices.reversed() where layers[index].isVisible {
            if let pixel = layers[index].pixel(at: point), let color = Self.sample(layers[index].image, x: pixel.x, y: pixel.y), color.a > 8 { return index }
        }
        return nil
    }

    /// The color seen at a point, for the eyedropper.
    public func color(at point: CGPoint) -> CGColor? {
        guard let index = layer(at: point), let pixel = layers[index].pixel(at: point), let color = Self.sample(layers[index].image, x: pixel.x, y: pixel.y), color.a > 0 else { return nil }
        let alpha = CGFloat(color.a)
        return CGColor(srgbRed: min(1, CGFloat(color.r) / alpha), green: min(1, CGFloat(color.g) / alpha), blue: min(1, CGFloat(color.b) / alpha), alpha: 1)
    }
}

extension PhotoLayer {
    /// The same place and settings with other pixels.
    init(keeping other: PhotoLayer, image: CGImage, name: String, newID: Bool = false) {
        if newID {
            self.init(name: name, image: image, origin: other.origin)
        } else {
            self = other
            self.name = name
            self.image = image
        }
        origin = other.origin
        scaleX = other.scaleX
        scaleY = other.scaleY
        opacity = other.opacity
        isVisible = other.isVisible
    }
}
