import Foundation
@_spi(WindowsDrawing) import CoreGraphics

public let kCIInputImageKey: String = "inputImage"
public let kCIInputRadiusKey: String = "inputRadius"
public let kCIInputSaturationKey: String = "inputSaturation"
public let kCIInputBrightnessKey: String = "inputBrightness"
public let kCIInputContrastKey: String = "inputContrast"

public final class CIVector: NSObject {
    fileprivate let value: SIMD4<Double>

    public init(x: CGFloat, y: CGFloat, z: CGFloat, w: CGFloat) {
        value = SIMD4(Double(x), Double(y), Double(z), Double(w))
        super.init()
    }
}

public enum CIFormat: Sendable {
    case BGRA8
}

public final class CIImage: NSObject {
    enum Operation {
        case colorMatrix(red: SIMD3<Double>, green: SIMD3<Double>, blue: SIMD3<Double>)
        case affineTransform(CGAffineTransform)
        case gaussianBlur(radius: Double)
        case colorControls(saturation: Double, brightness: Double, contrast: Double)
    }

    let sourceImage: CGImage?
    let clamped: Bool
    let cropRect: CGRect?
    let operations: [Operation]
    public let extent: CGRect

    public init(cgImage image: CGImage) {
        sourceImage = image
        clamped = false
        cropRect = nil
        operations = []
        extent = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        super.init()
    }

    init(sourceImage: CGImage?, extent: CGRect, clamped: Bool, cropRect: CGRect?, operations: [Operation]) {
        self.sourceImage = sourceImage
        self.extent = extent
        self.clamped = clamped
        self.cropRect = cropRect
        self.operations = operations
        super.init()
    }

    public func clampedToExtent() -> CIImage {
        CIImage(sourceImage: sourceImage, extent: .infinite, clamped: true, cropRect: cropRect, operations: operations)
    }

    public func cropped(to rect: CGRect) -> CIImage {
        let nextExtent = extent.isInfinite ? rect : extent.intersection(rect)
        return CIImage(sourceImage: sourceImage, extent: nextExtent, clamped: clamped, cropRect: rect, operations: operations)
    }

    public func applyingFilter(_ filterName: String, parameters params: [String: Any] = [:]) -> CIImage {
        var combined = params
        combined[kCIInputImageKey] = self
        return CIFilter(name: filterName, parameters: combined)?.outputImage ?? self
    }

    public func transformed(by transform: CGAffineTransform) -> CIImage {
        let determinant = transform.a * transform.d - transform.b * transform.c
        guard determinant.isFinite, determinant != 0, transform.tx.isFinite, transform.ty.isFinite else {
            return CIImage(sourceImage: nil, extent: .null, clamped: false, cropRect: nil, operations: [])
        }
        let bounds = extent.isInfinite ? extent : extent.applying(transform)
        return CIImage(sourceImage: sourceImage, extent: bounds, clamped: clamped,
                       cropRect: cropRect?.applying(transform), operations: operations + [.affineTransform(transform)])
    }

    public func applyingGaussianBlur(sigma: Double) -> CIImage {
        applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: sigma])
    }
}

public final class CIFilter: NSObject {
    public let name: String
    private var parameters: [String: Any]

    public init?(name: String) {
        guard !name.isEmpty else { return nil }
        self.name = name
        self.parameters = [:]
        super.init()
    }

    public init?(name: String, parameters params: [String: Any]?) {
        guard !name.isEmpty else { return nil }
        self.name = name
        self.parameters = params ?? [:]
        super.init()
    }

    public func setValue(_ value: Any?, forKey key: String) {
        parameters[key] = value
    }

    public func value(forKey key: String) -> Any? {
        parameters[key]
    }

    public var outputImage: CIImage? {
        guard let input = parameters[kCIInputImageKey] as? CIImage else { return nil }
        switch name {
        case "CIColorMatrix":
            guard let red = matrixRow("inputRVector", default: SIMD4(1, 0, 0, 0)),
                  let green = matrixRow("inputGVector", default: SIMD4(0, 1, 0, 0)),
                  let blue = matrixRow("inputBVector", default: SIMD4(0, 0, 1, 0)),
                  red.w == 0, green.w == 0, blue.w == 0,
                  matrixRow("inputAVector", default: SIMD4(0, 0, 0, 1)) == SIMD4(0, 0, 0, 1),
                  matrixRow("inputBiasVector", default: .zero) == .zero else { return nil }
            let matrix = CIImage.Operation.colorMatrix(
                red: SIMD3(red.x, red.y, red.z), green: SIMD3(green.x, green.y, green.z), blue: SIMD3(blue.x, blue.y, blue.z))
            return CIImage(sourceImage: input.sourceImage, extent: input.extent, clamped: input.clamped,
                           cropRect: input.cropRect, operations: input.operations + [matrix])
        case "CIGaussianBlur":
            let radius = Self.doubleValue(parameters[kCIInputRadiusKey]) ?? 10
            let nextExtent: CGRect
            if input.extent.isInfinite || !radius.isFinite || radius <= 0 {
                nextExtent = input.extent
            } else {
                let pad = CGFloat(ceil(radius * 3))
                nextExtent = input.extent.insetBy(dx: -pad, dy: -pad)
            }
            return CIImage(sourceImage: input.sourceImage, extent: nextExtent, clamped: input.clamped,
                           cropRect: input.cropRect, operations: input.operations + [.gaussianBlur(radius: radius)])
        case "CIColorControls":
            let saturation = Self.doubleValue(parameters[kCIInputSaturationKey]) ?? 1
            let brightness = Self.doubleValue(parameters[kCIInputBrightnessKey]) ?? 0
            let contrast = Self.doubleValue(parameters[kCIInputContrastKey]) ?? 1
            return CIImage(sourceImage: input.sourceImage, extent: input.extent, clamped: input.clamped,
                           cropRect: input.cropRect,
                           operations: input.operations + [.colorControls(saturation: saturation, brightness: brightness, contrast: contrast)])
        default:
            return input
        }
    }

    private func matrixRow(_ key: String, default defaultValue: SIMD4<Double>) -> SIMD4<Double>? {
        guard let parameter = parameters[key] else { return defaultValue }
        guard let row = (parameter as? CIVector)?.value, row.x.isFinite, row.y.isFinite,
              row.z.isFinite, row.w.isFinite else { return nil }
        return row
    }

    private static func doubleValue(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let f = value as? CGFloat { return Double(f) }
        if let f = value as? Float { return Double(f) }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber { return n.doubleValue }
        return nil
    }
}

public final class CIContext: NSObject {
    private let preservesEncodedColors: Bool

    public struct Option: RawRepresentable, Equatable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public static let workingColorSpace = Self("working_color_space")
        public static let outputColorSpace = Self("output_color_space")
    }

    public override init() {
        preservesEncodedColors = false
        super.init()
    }

    public init(options: [Option: Any]?) {
        preservesEncodedColors = options?[.workingColorSpace] is NSNull && options?[.outputColorSpace] is NSNull
        super.init()
    }

    public func createCGImage(_ image: CIImage, from fromRect: CGRect, format: CIFormat, colorSpace: CGColorSpace?) -> CGImage? {
        if let colorSpace, let source = image.sourceImage, colorSpace != source.colorSpace { return nil }
        return createCGImage(image, from: fromRect)
    }

    public func createCGImage(_ image: CIImage, from fromRect: CGRect) -> CGImage? {
        #if os(Windows)
        guard var current = image.sourceImage, current.hasValidWindowsBitmap else { return nil }
        var rasterBounds = CGRect(x: 0, y: 0, width: current.width, height: current.height)
        for operation in image.operations {
            switch operation {
            case let .colorMatrix(red, green, blue):
                guard preservesEncodedColors, let result = Self.applyColorMatrix(current, red: red, green: green, blue: blue) else { return nil }
                current = result
            case .affineTransform(let transform):
                let transformedBounds = rasterBounds.applying(transform).integral
                guard let result = Self.resample(current, from: rasterBounds, to: transformedBounds, using: transform) else { return nil }
                current = result
                rasterBounds = transformedBounds
            case .gaussianBlur(let radius):
                guard radius.isFinite, radius > 0 else { continue }
                if radius <= 64, let native = current.applyingGaussianBlur(sigma: CGFloat(radius), opaque: image.clamped) {
                    current = native
                } else if let blurred = Self.boxBlurBGRA(current, sigma: radius, clampEdges: image.clamped) {
                    current = blurred
                }
            case .colorControls(let saturation, let brightness, let contrast):
                if let adjusted = Self.applyColorControls(current, saturation: saturation, brightness: brightness, contrast: contrast) {
                    current = adjusted
                }
            }
        }
        let target = fromRect.isInfinite ? rasterBounds : fromRect.integral
        if target == rasterBounds {
            return current
        }
        let topDown = CGRect(x: target.minX - rasterBounds.minX, y: rasterBounds.maxY - target.maxY,
                             width: target.width, height: target.height)
        return current.cropping(to: topDown) ?? current
        #else
        return image.sourceImage
        #endif
    }

    #if os(Windows)
    private static func resample(_ image: CGImage, from source: CGRect, to destination: CGRect,
                                 using transform: CGAffineTransform) -> CGImage? {
        guard !destination.isNull, !destination.isEmpty, destination.minX.isFinite, destination.minY.isFinite,
              let width = Int(exactly: destination.width), let height = Int(exactly: destination.height),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else {
            return nil
        }
        context.interpolationQuality = .high
        context.translateBy(x: -destination.minX, y: -destination.minY)
        context.concatenate(transform)
        context.draw(image, in: source)
        return context.makeImage()
    }

    /// With identity alpha and zero bias, the RGB transform can operate on premultiplied pixels directly.
    private static func applyColorMatrix(_ image: CGImage, red: SIMD3<Double>, green: SIMD3<Double>, blue: SIMD3<Double>) -> CGImage? {
        var pixels = image.windowsBGRA
        let valid = pixels.withUnsafeMutableBytes { storage in
            let bytes = storage.bindMemory(to: UInt8.self)
            for i in stride(from: 0, to: bytes.count, by: 4) {
                let rgb = SIMD3(Double(bytes[i + 2]), Double(bytes[i + 1]), Double(bytes[i]))
                let alpha = Double(bytes[i + 3])
                let output = SIMD3((rgb * blue).sum(), (rgb * green).sum(), (rgb * red).sum())
                guard output.x.isFinite, output.y.isFinite, output.z.isFinite else { return false }
                let clamped = pointwiseMax(.zero, pointwiseMin(output, SIMD3(repeating: alpha)))
                bytes[i] = UInt8(clamped.x.rounded())
                bytes[i + 1] = UInt8(clamped.y.rounded())
                bytes[i + 2] = UInt8(clamped.z.rounded())
            }
            return true
        }
        guard valid else { return nil }
        return CGImage(width: image.width, height: image.height, alphaInfo: image.alphaInfo, windowsBGRA: pixels)
    }

    /// Three-pass separable box blur approximating a Gaussian with standard deviation `sigma`.
    private static func boxBlurBGRA(_ image: CGImage, sigma: Double, clampEdges: Bool) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, width <= 16_777_216 / height else { return nil }
        let radius = max(1, Int((sigma * sqrt(12.0 / 3.0) * 0.5).rounded()))
        let pixelCount = width * height
        var source = [UInt8](image.windowsBGRA)
        guard source.count == pixelCount * 4 else { return nil }
        if clampEdges {
            for i in stride(from: 0, to: source.count, by: 4) {
                let a = Int(source[i + 3])
                if a > 0 && a < 255 {
                    source[i] = UInt8(min(255, (Int(source[i]) * 255 + a / 2) / a))
                    source[i + 1] = UInt8(min(255, (Int(source[i + 1]) * 255 + a / 2) / a))
                    source[i + 2] = UInt8(min(255, (Int(source[i + 2]) * 255 + a / 2) / a))
                }
                source[i + 3] = 255
            }
        }
        var temp = [UInt8](repeating: 0, count: source.count)
        let window = 2 * radius + 1
        let half = window / 2

        for _ in 0..<3 {
            // Horizontal pass: source -> temp
            for y in 0..<height {
                let row = y * width
                var sumB = 0, sumG = 0, sumR = 0, sumA = 0
                for dx in -radius...radius {
                    let sx = clampEdges ? max(0, min(width - 1, dx)) : dx
                    if sx >= 0 && sx < width {
                        let idx = (row + sx) * 4
                        sumB += Int(source[idx])
                        sumG += Int(source[idx + 1])
                        sumR += Int(source[idx + 2])
                        sumA += Int(source[idx + 3])
                    }
                }
                for x in 0..<width {
                    let dst = (row + x) * 4
                    temp[dst] = UInt8((sumB + half) / window)
                    temp[dst + 1] = UInt8((sumG + half) / window)
                    temp[dst + 2] = UInt8((sumR + half) / window)
                    temp[dst + 3] = UInt8((sumA + half) / window)
                    let outX = x - radius
                    let inX = x + radius + 1
                    let removeX = clampEdges ? max(0, min(width - 1, outX)) : outX
                    if removeX >= 0 && removeX < width {
                        let idx = (row + removeX) * 4
                        sumB -= Int(source[idx])
                        sumG -= Int(source[idx + 1])
                        sumR -= Int(source[idx + 2])
                        sumA -= Int(source[idx + 3])
                    }
                    let addX = clampEdges ? max(0, min(width - 1, inX)) : inX
                    if addX >= 0 && addX < width {
                        let idx = (row + addX) * 4
                        sumB += Int(source[idx])
                        sumG += Int(source[idx + 1])
                        sumR += Int(source[idx + 2])
                        sumA += Int(source[idx + 3])
                    }
                }
            }

            // Vertical pass: temp -> source
            for x in 0..<width {
                var sumB = 0, sumG = 0, sumR = 0, sumA = 0
                for dy in -radius...radius {
                    let sy = clampEdges ? max(0, min(height - 1, dy)) : dy
                    if sy >= 0 && sy < height {
                        let idx = (sy * width + x) * 4
                        sumB += Int(temp[idx])
                        sumG += Int(temp[idx + 1])
                        sumR += Int(temp[idx + 2])
                        sumA += Int(temp[idx + 3])
                    }
                }
                for y in 0..<height {
                    let dst = (y * width + x) * 4
                    source[dst] = UInt8((sumB + half) / window)
                    source[dst + 1] = UInt8((sumG + half) / window)
                    source[dst + 2] = UInt8((sumR + half) / window)
                    source[dst + 3] = UInt8((sumA + half) / window)
                    let outY = y - radius
                    let inY = y + radius + 1
                    let removeY = clampEdges ? max(0, min(height - 1, outY)) : outY
                    if removeY >= 0 && removeY < height {
                        let idx = (removeY * width + x) * 4
                        sumB -= Int(temp[idx])
                        sumG -= Int(temp[idx + 1])
                        sumR -= Int(temp[idx + 2])
                        sumA -= Int(temp[idx + 3])
                    }
                    let addY = clampEdges ? max(0, min(height - 1, inY)) : inY
                    if addY >= 0 && addY < height {
                        let idx = (addY * width + x) * 4
                        sumB += Int(temp[idx])
                        sumG += Int(temp[idx + 1])
                        sumR += Int(temp[idx + 2])
                        sumA += Int(temp[idx + 3])
                    }
                }
            }
        }
        return CGImage(width: width, height: height, alphaInfo: image.alphaInfo, windowsBGRA: Data(source))
    }

    private static func applyColorControls(_ image: CGImage, saturation: Double, brightness: Double, contrast: Double) -> CGImage? {
        var bytes = [UInt8](image.windowsBGRA)
        guard bytes.count == image.width * image.height * 4 else { return nil }
        for i in stride(from: 0, to: bytes.count, by: 4) {
            let a = Double(bytes[i + 3]) / 255.0
            guard a > 0 else { continue }
            var b = Double(bytes[i]) / (255.0 * a)
            var g = Double(bytes[i + 1]) / (255.0 * a)
            var r = Double(bytes[i + 2]) / (255.0 * a)
            let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
            r = luma + (r - luma) * saturation
            g = luma + (g - luma) * saturation
            b = luma + (b - luma) * saturation
            r = (r - 0.5) * contrast + 0.5 + brightness
            g = (g - 0.5) * contrast + 0.5 + brightness
            b = (b - 0.5) * contrast + 0.5 + brightness
            bytes[i] = UInt8((min(1, max(0, b)) * a * 255.0).rounded())
            bytes[i + 1] = UInt8((min(1, max(0, g)) * a * 255.0).rounded())
            bytes[i + 2] = UInt8((min(1, max(0, r)) * a * 255.0).rounded())
        }
        return CGImage(width: image.width, height: image.height, alphaInfo: image.alphaInfo, windowsBGRA: Data(bytes))
    }
    #endif
}
