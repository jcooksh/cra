#if os(Windows)
import Foundation

public enum NSImageScaling: Equatable {
    case scaleProportionallyDown, scaleAxesIndependently, scaleProportionallyUpOrDown, scaleNone
    @_spi(WindowsHosting) case scaleProportionallyToFill
}

public enum NSImageAlignment {
    case alignCenter, alignTop, alignTopLeft, alignTopRight, alignLeft, alignBottom, alignBottomLeft, alignBottomRight, alignRight
}

open class NSImageView: NSControl {
    public var image: NSImage? { didSet { updateSymbol() } }
    public var symbolConfiguration: NSImage.SymbolConfiguration? { didSet { updateSymbol() } }
    public var imageScaling: NSImageScaling = .scaleProportionallyDown { didSet { needsDisplay = true } }
    public var imageAlignment: NSImageAlignment = .alignCenter { didSet { needsDisplay = true } }
    public var contentTintColor: NSColor? { didSet { needsDisplay = true } }
    private var configuredSymbol: NSImage?
    private var displayedImage: NSImage? { configuredSymbol ?? image }

    public convenience init(image: NSImage) {
        self.init(frame: NSRect(origin: .zero, size: image.size))
        self.image = image
    }

    open override var fittingSize: NSSize { displayedImage?.size ?? .zero }
    open override var mouseDownCanMoveWindow: Bool { true }

    private func updateSymbol() {
        configuredSymbol = symbolConfiguration.flatMap { image?.withSymbolConfiguration($0) }
        needsDisplay = true
    }

    @MainActor open override func draw(_ dirtyRect: NSRect) {
        guard let image = displayedImage, image.size.width > 0, image.size.height > 0,
              !bounds.isEmpty, let context = NSGraphicsContext.current?.cgContext else { return }
        let size = destinationSize(for: image.size)
        var x = bounds.midX - size.width / 2
        var y = bounds.midY - size.height / 2
        switch imageAlignment {
        case .alignLeft, .alignTopLeft, .alignBottomLeft:
            x = bounds.minX
        case .alignRight, .alignTopRight, .alignBottomRight:
            x = bounds.maxX - size.width
        default:
            break
        }
        switch imageAlignment {
        case .alignTop, .alignTopLeft, .alignTopRight:
            y = isFlipped ? bounds.minY : bounds.maxY - size.height
        case .alignBottom, .alignBottomLeft, .alignBottomRight:
            y = isFlipped ? bounds.maxY - size.height : bounds.minY
        default:
            break
        }
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: bounds)
        image.draw(in: NSRect(origin: NSPoint(x: x, y: y), size: size), tint: contentTintColor ?? .labelColor)
    }

    private func destinationSize(for size: NSSize) -> NSSize {
        switch imageScaling {
        case .scaleNone:
            return size
        case .scaleAxesIndependently:
            return bounds.size
        case .scaleProportionallyDown, .scaleProportionallyUpOrDown, .scaleProportionallyToFill:
            let x = bounds.width / size.width
            let y = bounds.height / size.height
            let fit = imageScaling == .scaleProportionallyToFill ? max(x, y) : min(x, y)
            let scale = imageScaling == .scaleProportionallyDown ? min(1, fit) : fit
            return NSSize(width: size.width * scale, height: size.height * scale)
        }
    }
}
#endif
