#if os(Windows)
import CoreGraphics
import Foundation
import CraDrawing
import WinHost

/// A per-pixel Windows shadow behind an owned app window. Its transparent
/// center and tool-window policy leave focus and pointer input with the host.
@MainActor
public final class WindowsWindowShadow {
    private weak var owner: NSWindow?
    private let margin: CGFloat
    private var cornerRadius: CGFloat
    private let radius: CGFloat
    private let drop: CGFloat
    private let opacity: CGFloat
    private var observer: UUID?
    private var window: UnsafeMutableRawPointer?
    private var ownerHandle: UnsafeMutableRawPointer?
    private var uploadedSize: CGSize?
    private var uploadedScale: CGFloat = 0
    private var positionedFrame: NSRect?
    public private(set) var isVisible = false

    public init(owner: NSWindow, margin: CGFloat, cornerRadius: CGFloat, radius: CGFloat, drop: CGFloat, opacity: CGFloat) {
        self.owner = owner
        self.margin = margin
        self.cornerRadius = cornerRadius
        self.radius = radius
        self.drop = drop
        self.opacity = opacity
        observer = owner.addPlatformPresentationObserver { [weak self] in self?.update() }
        update()
    }

    deinit { MainActor.assumeIsolated { dispose() } }

    public func close() { dispose() }

    func refresh() {
        cornerRadius = owner?.contentView?.layer?.cornerRadius ?? cornerRadius
        uploadedSize = nil
        update()
    }

    private func dispose() {
        if let observer { owner?.removePlatformPresentationObserver(observer) }
        observer = nil
        craWindowShadowClose(window)
        window = nil
        isVisible = false
    }

    public var isBehindOwner: Bool { craWindowShadowIsBehind(window, ownerHandle) != 0 }

    private func update() {
        guard let owner, let handle = owner.nativeWindowHandle, owner.isVisible,
              !owner.isMiniaturized, craSystemHighContrast() == 0,
              margin.isFinite, margin > 0, radius.isFinite, radius > 0,
              drop.isFinite, opacity.isFinite, cornerRadius.isFinite else {
            craWindowShadowClose(window)
            window = nil
            ownerHandle = nil
            isVisible = false
            return
        }
        if ownerHandle != handle || window == nil {
            craWindowShadowClose(window)
            window = craWindowShadowCreate(handle)
            ownerHandle = handle
            uploadedSize = nil
            positionedFrame = nil
        }
        guard let window else { return }
        let scale = owner.backingScaleFactor
        let deviceMargin = margin * scale
        guard deviceMargin <= 1536 else { return }
        let inset = Int32(deviceMargin.rounded())
        let size = owner.frame.size
        let frame = owner.frame
        if uploadedSize == size && uploadedScale == scale {
            if positionedFrame != frame || !isBehindOwner {
                isVisible = craWindowShadowMove(window, handle, inset) != 0
                positionedFrame = isVisible ? frame : nil
            }
            return
        }
        guard let bitmap = shadowBitmap(size: size), let pixels = bitmap.pixels else { return }
        defer { craFreeImageBuffer(pixels) }
        isVisible = craWindowShadowPresent(window, handle, pixels, bitmap.width, bitmap.height, inset) != 0
        if isVisible {
            uploadedSize = size
            uploadedScale = scale
            positionedFrame = frame
        }
    }

    private func shadowBitmap(size: CGSize) -> CraImagePixels? {
        let total = CGSize(width: size.width + 2 * margin, height: size.height + 2 * margin)
        guard size.width > 0, size.height > 0, total.width.isFinite, total.height.isFinite else { return nil }
        let sampleScale = min(256 / total.width, 512 / total.height, 1)
        let sigma = Float(radius * sampleScale)
        guard sigma > 0, sigma <= 64 else { return nil }
        let width = max(1, Int((total.width * sampleScale).rounded(.down)))
        let height = max(1, Int((total.height * sampleScale).rounded(.down)))
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let source = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                     bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else { return nil }
        func path(offset: CGFloat, width: Int, height: Int) -> CGPath {
            let x = CGFloat(width) / total.width
            let y = CGFloat(height) / total.height
            let bar = CGRect(x: margin * x, y: (margin - offset) * y, width: size.width * x, height: size.height * y)
            return CGPath(roundedRect: bar, cornerWidth: cornerRadius * x, cornerHeight: cornerRadius * y, transform: nil)
        }
        source.setFillColor(CGColor(gray: 0, alpha: opacity))
        source.addPath(path(offset: drop, width: width, height: height))
        source.fillPath()
        guard let input = source.data else { return nil }
        var blurred = CraImagePixels()
        guard craCreateBlurredImage(input.assumingMemoryBound(to: UInt8.self), UInt32(width), UInt32(height),
                                    UInt32(width), sigma, &blurred) != 0,
              let pixels = blurred.pixels else { return nil }
        let blurredWidth = Int(blurred.width)
        let blurredHeight = Int(blurred.height)
        guard let cutout = CGContext(data: pixels, width: blurredWidth, height: blurredHeight, bitsPerComponent: 8,
                                     bytesPerRow: blurredWidth * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info) else {
            craFreeImageBuffer(pixels)
            return nil
        }
        cutout.setBlendMode(.clear)
        cutout.addPath(path(offset: 0, width: blurredWidth, height: blurredHeight))
        cutout.fillPath()
        guard cutout.data != nil else {
            craFreeImageBuffer(pixels)
            return nil
        }
        return blurred
    }
}
#endif
