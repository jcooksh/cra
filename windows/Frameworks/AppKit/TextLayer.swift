import CoreGraphics
import CraControls
import Foundation

public enum CATextLayerAlignmentMode: Int32 { case left, center, right, justified, natural }
public enum CATextLayerTruncationMode { case none, end }

public final class CATextLayer: CALayer {
    public var string: Any? {
        get { text }
        set {
            if let value = newValue as? NSAttributedString {
                text = NSAttributedString(attributedString: value)
            } else {
                text = newValue as? String
            }
            textChanged("string")
        }
    }

    public var font: NSFont? { didSet { if font != oldValue { textChanged("font") } } }
    public var fontSize: CGFloat = 36 { didSet { if fontSize != oldValue { textChanged("fontSize") } } }
    public var foregroundColor: CGColor? = NSColor.white.cgColor {
        didSet { if foregroundColor != oldValue { textChanged("foregroundColor") } }
    }
    public var alignmentMode: CATextLayerAlignmentMode = .natural {
        didSet { if alignmentMode != oldValue { textChanged("alignmentMode") } }
    }
    public var truncationMode: CATextLayerTruncationMode = .none {
        didSet { if truncationMode != oldValue { textChanged("truncationMode") } }
    }
    public var isWrapped = false { didSet { if isWrapped != oldValue { textChanged("wrapped") } } }

    private var text: Any?
    private var cachedRaster: (size: LayerRasterSize, bounds: CGSize, appearance: NSAppearance, pixels: Data)?

    private func textChanged(_ key: String) {
        cachedRaster = nil
        propertyChanged(key)
    }

    func raster(in bounds: CGSize, transform: CGAffineTransform) -> (size: LayerRasterSize, pixels: Data)? {
        let deviceScale = max(hypot(transform.a, transform.b), hypot(transform.c, transform.d))
        let preferredScale = contentsScale.isFinite ? max(1, contentsScale) : 1
        let scale = max(deviceScale, preferredScale)
        guard let size = LayerRasterSize(bounds, transform: CGAffineTransform(scaleX: scale, y: scale)) else { return nil }
        let appearance = NSAppearance.currentDrawing()
        if let cachedRaster, cachedRaster.size == size, cachedRaster.bounds == bounds, cachedRaster.appearance == appearance {
            return (size, cachedRaster.pixels)
        }

        let value: NSAttributedString
        let defaultFont: NSFont
        let defaultColor: NSColor
        if let attributed = text as? NSAttributedString {
            value = attributed
            defaultFont = .systemFont(ofSize: 13)
            defaultColor = .white
        } else if let plain = text as? String {
            value = NSAttributedString(string: plain)
            defaultFont = font ?? .systemFont(ofSize: fontSize)
            defaultColor = foregroundColor.flatMap(NSColor.init(cgColor:)) ?? .white
        } else {
            return nil
        }
        guard !value.string.isEmpty else { return nil }

        let line = NativeAttributedLine(value, defaultFont: defaultFont, defaultColor: defaultColor,
                                        scale: CGFloat(size.height) / bounds.height)
        var pixels = Data(count: size.width * size.height * 4)
        let rendered = pixels.withUnsafeMutableBytes { buffer in
            line.text.withUnsafeBufferPointer { text in
                line.runs.withUnsafeBufferPointer { runs in
                    craRasterizeLayerText(buffer.bindMemory(to: UInt8.self).baseAddress, UInt32(size.width), UInt32(size.height),
                                          text.baseAddress, UInt32(text.count), runs.baseAddress, UInt32(runs.count),
                                          alignmentMode.rawValue, truncationMode == .end ? 1 : 0, isWrapped ? 1 : 0)
                }
            }
        }
        guard rendered != 0 else { return nil }
        cachedRaster = (size, bounds, appearance, pixels)
        return (size, pixels)
    }
}
