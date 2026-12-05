#if os(Windows)
import Foundation
import CraCoreDrawing

/// Draws CoreGraphics commands into a borrowed Win32 device context for one paint pass.
public enum WindowsCoreGraphics {
    @discardableResult
    public static func draw(in dc: UnsafeMutableRawPointer, clip: CGRect, transform: CGAffineTransform = .identity,
                            _ draw: (CGContext) -> Void) -> Bool {
        guard !clip.isEmpty, !clip.isInfinite else { return false }
        let renderer = Canvas(dc: dc, clip: clip)
        let context = CGContext(output: renderer.consume)
        context.clip(to: clip)
        context.concatenate(transform)
        draw(context)
        return renderer.finish(inDeviceColorSpace: context.compositesInDeviceColorSpace)
    }

    final class Canvas {
        let dc: UnsafeMutableRawPointer?
        let clip: CGRect
        var handle: OpaquePointer?
        var failed = false
        var finished = false

        init(dc: UnsafeMutableRawPointer, clip: CGRect) { self.dc = dc; self.clip = clip }
        init(bitmap: OpaquePointer) { dc = nil; clip = .zero; handle = bitmap }
        deinit { if let handle { craGraphicsDestroy(handle) } }

        func consume(_ command: CGDrawingCommand) {
            guard !failed, !finished else { return }
            if handle == nil, let dc {
                handle = craGraphicsCreate(dc, Double(clip.minX), Double(clip.minY), Double(clip.width), Double(clip.height))
            }
            guard let handle else { failed = true; return }
            switch command {
            case .beginTransparencyLayer(let state):
                failed = craGraphicsBeginLayer(handle, Double(state.alpha), state.blendMode == .clear ? 1 : 0) == 0
            case .endTransparencyLayer:
                failed = craGraphicsEndLayer(handle) == 0
            case .draw(let path, let mode, let state):
                failed = !Self.draw(path, mode: mode, state: state, on: handle)
            case .bitmapBGRA(let pixels, let width, let height, let rect, let state):
                failed = !Self.drawBGRA(pixels, width: width, height: height, rect: rect, state: state, on: handle)
            }
        }

        func finish(inDeviceColorSpace: Bool) -> Bool {
            finished = true
            defer {
                if let handle { craGraphicsDestroy(handle) }
                handle = nil
            }
            if failed { return false }
            guard let handle else { return true }
            return craGraphicsFinish(handle, inDeviceColorSpace ? 1 : 0) != 0
        }

        private static func beginDrawing(_ state: CGGraphicsState, on handle: OpaquePointer) -> Bool {
            guard craGraphicsBeginPath(handle) != 0 else { return false }
            for clip in state.clips {
                let clipped = withElements(of: clip.path) {
                    craGraphicsIntersectClip(handle, $0, $1, clip.fillRule == .evenOdd ? 1 : 0) != 0
                }
                guard clipped else { return false }
            }
            return true
        }

        private static func drawBGRA(_ pixels: Data, width: Int, height: Int, rect: CGRect,
                                     state: CGGraphicsState, on handle: OpaquePointer) -> Bool {
            guard beginDrawing(state, on: handle) else { return false }
            let tl = CGPoint(x: rect.minX, y: rect.maxY).applying(state.transform)
            let tr = CGPoint(x: rect.maxX, y: rect.maxY).applying(state.transform)
            let bl = CGPoint(x: rect.minX, y: rect.minY).applying(state.transform)
            let dest = CraGraphicsTransform(a: Double(tr.x - tl.x), b: Double(tr.y - tl.y),
                                            c: Double(bl.x - tl.x), d: Double(bl.y - tl.y),
                                            tx: Double(tl.x), ty: Double(tl.y))
            return pixels.withUnsafeBytes {
                craGraphicsDrawBGRA(handle, $0.baseAddress, Int32(width), Int32(height), dest, Double(state.alpha),
                                    state.interpolationQuality.rawValue, shadow(state)) != 0
            }
        }

        private static func draw(_ path: CGPath, mode: CGPathDrawingMode, state: CGGraphicsState,
                                 on handle: OpaquePointer) -> Bool {
            guard beginDrawing(state, on: handle) else { return false }
            let t = state.transform
            let transform = CraGraphicsTransform(a: Double(t.a), b: Double(t.b), c: Double(t.c), d: Double(t.d),
                                                 tx: Double(t.tx), ty: Double(t.ty))
            let style = CraGraphicsStyle(transform: transform, shadow: shadow(state), fill: argb(state.fillColor, alpha: state.alpha),
                                         stroke: argb(state.strokeColor, alpha: state.alpha),
                                         width: Double(state.lineWidth), cap: cap(state.lineCap), join: join(state.lineJoin),
                                         mode: paintMode(mode), clear: state.blendMode == .clear ? 1 : 0)
            return withElements(of: path) { craGraphicsDrawPath(handle, $0, $1, style) != 0 }
        }

        private static func withElements(of path: CGPath,
                                         _ draw: (UnsafePointer<CraGraphicsElement>?, Int32) -> Bool) -> Bool {
            let elements = path.elements.map { item -> CraGraphicsElement in
                func element(_ verb: CraGraphicsVerb, _ a: CGPoint = .zero, _ b: CGPoint = .zero,
                             _ c: CGPoint = .zero) -> CraGraphicsElement {
                    CraGraphicsElement(verb: verb, x1: Double(a.x), y1: Double(a.y), x2: Double(b.x), y2: Double(b.y),
                                       x3: Double(c.x), y3: Double(c.y))
                }
                switch item {
                case .move(let p): return element(CraGraphicsMove, p)
                case .line(let p): return element(CraGraphicsLine, p)
                case .quadCurve(let c, let p): return element(CraGraphicsQuad, c, p)
                case .curve(let a, let b, let p): return element(CraGraphicsCubic, a, b, p)
                case .close: return element(CraGraphicsClose)
                }
            }
            guard let count = Int32(exactly: elements.count) else { return false }
            return elements.withUnsafeBufferPointer { draw($0.baseAddress, count) }
        }

        private static func shadow(_ state: CGGraphicsState) -> CraGraphicsShadow {
            guard state.blendMode != .clear, let value = state.shadow else { return CraGraphicsShadow() }
            return CraGraphicsShadow(offsetX: Double(value.offset.width), offsetY: Double(value.offset.height),
                                     blur: Double(value.blur), color: argb(value.color, alpha: 1),
                                     projectsSourceOnly: value.projectsSourceOnly ? 1 : 0)
        }

        private static func argb(_ color: CGColor, alpha: CGFloat) -> UInt32 {
            func byte(_ value: CGFloat) -> UInt32 { UInt32((value * 255).rounded()) }
            return byte(color.alpha * alpha) << 24 | byte(color.red) << 16 | byte(color.green) << 8 | byte(color.blue)
        }

        private static func cap(_ cap: CGLineCap) -> CraGraphicsLineCap {
            switch cap {
            case .butt: return CraGraphicsButt
            case .round: return CraGraphicsRoundCap
            case .square: return CraGraphicsSquare
            }
        }

        private static func join(_ join: CGLineJoin) -> CraGraphicsLineJoin {
            switch join {
            case .miter: return CraGraphicsMiter
            case .round: return CraGraphicsRoundJoin
            case .bevel: return CraGraphicsBevel
            }
        }

        private static func paintMode(_ mode: CGPathDrawingMode) -> CraGraphicsPaintMode {
            switch mode {
            case .fill: return CraGraphicsFill
            case .eoFill: return CraGraphicsEvenOddFill
            case .stroke: return CraGraphicsStroke
            case .fillStroke: return CraGraphicsFillStroke
            case .eoFillStroke: return CraGraphicsEvenOddFillStroke
            }
        }
    }
}
#endif
