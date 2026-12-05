import CoreGraphics
import Foundation

public struct CACornerMask: OptionSet, Sendable {
    public let rawValue: UInt

    public init(rawValue: UInt) { self.rawValue = rawValue }

    public static let layerMinXMinYCorner = Self(rawValue: 1 << 0)
    public static let layerMaxXMinYCorner = Self(rawValue: 1 << 1)
    public static let layerMinXMaxYCorner = Self(rawValue: 1 << 2)
    public static let layerMaxXMaxYCorner = Self(rawValue: 1 << 3)

    static let all: Self = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
}

extension CALayer {
    var roundsCorners: Bool {
        cornerRadius.isFinite && cornerRadius > 0 && !maskedCorners.intersection(.all).isEmpty
    }

    var usesCustomCornerPath: Bool {
        cornerRadius.isFinite && cornerRadius > 0 && (maskedCorners != .all || cornerCurve == .continuous)
    }

    func cornerPath(in bounds: CGRect, inset: CGFloat = 0) -> CGPath? {
        guard roundsCorners, !bounds.isEmpty else { return nil }
        let rect = bounds.insetBy(dx: inset, dy: inset)
        guard !rect.isEmpty else { return nil }
        // The continuous corner eases into the flat edges. Two mirrored cubics
        // approximate the profile measured from native Quartz at 4x.
        let extensionFactor: CGFloat = cornerCurve == .continuous ? 1.47 : 1
        let radius = min(max(0, cornerRadius - inset), min(rect.width, rect.height) / (2 * extensionFactor))
        guard radius > 0 else { return nil }
        if cornerCurve == .circular && maskedCorners == .all {
            return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
        let extent = radius * extensionFactor
        let path = CGMutablePath()

        func add(_ corner: CACornerMask, x: CGFloat, y: CGFloat,
                 along: CGVector, across: CGVector) {
            func point(_ a: CGFloat, _ b: CGFloat) -> CGPoint {
                CGPoint(x: x + a * along.dx + b * across.dx, y: y + a * along.dy + b * across.dy)
            }
            guard maskedCorners.contains(corner) else {
                path.addLine(to: point(0, 0))
                return
            }
            path.addLine(to: point(extent, 0))
            if cornerCurve == .continuous {
                let middle = radius * 0.294
                let edgeControl = radius * 0.975
                path.addCurve(to: point(middle, middle),
                              control1: point(edgeControl, 0), control2: point(2 * middle, 0))
                path.addCurve(to: point(0, extent),
                              control1: point(0, 2 * middle), control2: point(0, edgeControl))
            } else {
                let tangent = radius * (1 - 4 * (sqrt(2.0) - 1) / 3)
                path.addCurve(to: point(0, radius),
                              control1: point(tangent, 0), control2: point(0, tangent))
            }
        }

        let start = maskedCorners.contains(.layerMinXMinYCorner) ? extent : 0
        path.move(to: CGPoint(x: rect.minX + start, y: rect.minY))
        add(.layerMaxXMinYCorner, x: rect.maxX, y: rect.minY, along: CGVector(dx: -1, dy: 0), across: CGVector(dx: 0, dy: 1))
        add(.layerMaxXMaxYCorner, x: rect.maxX, y: rect.maxY, along: CGVector(dx: 0, dy: -1), across: CGVector(dx: -1, dy: 0))
        add(.layerMinXMaxYCorner, x: rect.minX, y: rect.maxY, along: CGVector(dx: 1, dy: 0), across: CGVector(dx: 0, dy: -1))
        add(.layerMinXMinYCorner, x: rect.minX, y: rect.minY, along: CGVector(dx: 0, dy: 1), across: CGVector(dx: 1, dy: 0))
        path.closeSubpath()
        return path
    }
}
