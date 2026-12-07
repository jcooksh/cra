@_spi(WindowsDrawing) import AppKit
@_spi(WindowsDrawing) import CoreGraphics
import Foundation

public enum ColorRenderingMode: Equatable, Sendable {
    case nonLinear
    case linear
    case extendedLinear
}

public struct FillStyle: Equatable, Sendable {
    public var isEOFilled: Bool
    public var antialiased: Bool

    public init(eoFill: Bool = false, antialiased: Bool = true) {
        self.isEOFilled = eoFill
        self.antialiased = antialiased
    }
}

@MainActor
public struct GraphicsContext {
    public struct Shading {
        enum Kind {
            case color(Color)
        }

        let kind: Kind

        public static func color(_ color: Color) -> Shading {
            Shading(kind: .color(color))
        }

        public static func color(_ colorSpace: Color.RGBColorSpace = .sRGB, red: Double, green: Double, blue: Double, opacity: Double = 1) -> Shading {
            .color(Color(colorSpace, red: red, green: green, blue: blue, opacity: opacity))
        }

        public static func color(_ colorSpace: Color.RGBColorSpace = .sRGB, white: Double, opacity: Double = 1) -> Shading {
            .color(Color(colorSpace, white: white, opacity: opacity))
        }
    }

    private let cgContext: CGContext
    public var opacity: Double = 1

    init(cgContext: CGContext) {
        self.cgContext = cgContext
    }

    public func fill(_ path: Path, with shading: Shading, style: FillStyle = FillStyle()) {
        guard case .color(let color) = shading.kind else { return }
        cgContext.saveGState()
        cgContext.addPath(path.native)
        let resolved = opacity < 1 ? color.opacity(opacity) : color
        cgContext.setFillColor(resolved.native.cgColor)
        cgContext.fillPath(using: style.isEOFilled ? .evenOdd : .winding)
        cgContext.restoreGState()
    }

    public func stroke(_ path: Path, with shading: Shading, style: StrokeStyle) {
        guard case .color(let color) = shading.kind else { return }
        guard style.lineWidth.isFinite, style.lineWidth > 0 else { return }
        let strokePath = style.dash.isEmpty ? path.native :
            (path.native.dashedStrokePath(pattern: style.dash, phase: style.dashPhase, tolerance: 0.05) ?? path.native)
        cgContext.saveGState()
        cgContext.addPath(strokePath)
        cgContext.setLineWidth(style.lineWidth)
        cgContext.setLineCap(style.lineCap)
        cgContext.setLineJoin(style.lineJoin)
        let resolved = opacity < 1 ? color.opacity(opacity) : color
        cgContext.setStrokeColor(resolved.native.cgColor)
        cgContext.strokePath()
        cgContext.restoreGState()
    }

    public func stroke(_ path: Path, with shading: Shading, lineWidth: CGFloat = 1) {
        stroke(path, with: shading, style: StrokeStyle(lineWidth: lineWidth))
    }
}

private final class CanvasDrawingView: NSView {
    var renderer: (@MainActor (inout GraphicsContext, CGSize) -> Void)?

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    @MainActor override func draw(_ dirtyRect: NSRect) {
        guard let renderer, let cgContext = NSGraphicsContext.current?.cgContext, !bounds.isEmpty else { return }
        var context = GraphicsContext(cgContext: cgContext)
        renderer(&context, bounds.size)
    }
}

private struct CanvasRepresentable: NSViewRepresentable {
    let renderer: @MainActor (inout GraphicsContext, CGSize) -> Void

    func makeNSView(context: Context) -> CanvasDrawingView {
        let view = CanvasDrawingView(frame: .zero)
        view.renderer = renderer
        return view
    }

    func updateNSView(_ nsView: CanvasDrawingView, context: Context) {
        nsView.renderer = renderer
        nsView.needsDisplay = true
    }
}

public struct Canvas<Symbols: View>: View {
    private let renderer: @MainActor (inout GraphicsContext, CGSize) -> Void

    public init(opaque: Bool = false, colorMode: ColorRenderingMode = .nonLinear,
                rendersAsynchronously: Bool = false,
                renderer: @escaping @MainActor (inout GraphicsContext, CGSize) -> Void)
    where Symbols == EmptyView {
        self.renderer = renderer
    }

    public var body: some View {
        CanvasRepresentable(renderer: renderer)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@MainActor
public final class ImageRenderer<Content: View> {
    public var content: Content
    public var proposedSize: ProposedViewSize = .unspecified
    public var scale: CGFloat = 1
    public var isOpaque: Bool = false

    public init(content: Content) {
        self.content = content
    }

    public var cgImage: CGImage? {
        #if os(Windows)
        let host = NSHostingView(rootView: content)
        let fitted = host.fittingSize(proposedWidth: proposedSize.width, proposedHeight: proposedSize.height)
        let width = max(1, proposedSize.width ?? fitted.width)
        let height = max(1, proposedSize.height ?? fitted.height)
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        host.layoutSubtreeIfNeeded()
        let effectiveScale = scale.isFinite && scale > 0 ? scale : 1
        let pixelsWide = max(1, Int((width * effectiveScale).rounded(.up)))
        let pixelsHigh = max(1, Int((height * effectiveScale).rounded(.up)))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelsWide,
            pixelsHigh: pixelsHigh,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 32
        ) else { return nil }
        rep.size = NSSize(width: width, height: height)
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.cgImage
        #else
        return nil
        #endif
    }

    public var nsImage: NSImage? {
        guard let cg = cgImage else { return nil }
        let effectiveScale = scale.isFinite && scale > 0 ? scale : 1
        return NSImage(cgImage: cg, size: NSSize(width: CGFloat(cg.width) / effectiveScale,
                                                 height: CGFloat(cg.height) / effectiveScale))
    }
}
