import Foundation
import CoreGraphics

// Foundation's Windows NSValue supports scalar arrays, but not Objective-C
// struct encodings. Quartz transforms have sixteen double components on x64.
private let transformEncoding = "[16d]"

public extension NSValue {
    convenience init(caTransform3D value: CATransform3D) {
        var value = value
        self.init(bytes: &value, objCType: transformEncoding)
    }

    var caTransform3DValue: CATransform3D {
        guard String(cString: objCType) == transformEncoding else { return CATransform3DIdentity }
        var value = CATransform3DIdentity
        getValue(&value)
        return value
    }

    fileprivate var containsCATransform3D: Bool { String(cString: objCType) == transformEncoding }
}

extension CATransform3D {
    init?(animationValue: Any?) {
        if let matrix = animationValue as? CATransform3D { self = matrix }
        else if let boxed = animationValue as? NSValue, boxed.containsCATransform3D { self = boxed.caTransform3DValue }
        else { return nil }
    }
}

public struct CATransform3D: Equatable, Sendable {
    public var m11, m12, m13, m14: CGFloat
    public var m21, m22, m23, m24: CGFloat
    public var m31, m32, m33, m34: CGFloat
    public var m41, m42, m43, m44: CGFloat

    public init(m11: CGFloat, m12: CGFloat, m13: CGFloat, m14: CGFloat,
                m21: CGFloat, m22: CGFloat, m23: CGFloat, m24: CGFloat,
                m31: CGFloat, m32: CGFloat, m33: CGFloat, m34: CGFloat,
                m41: CGFloat, m42: CGFloat, m43: CGFloat, m44: CGFloat) {
        (self.m11, self.m12, self.m13, self.m14) = (m11, m12, m13, m14)
        (self.m21, self.m22, self.m23, self.m24) = (m21, m22, m23, m24)
        (self.m31, self.m32, self.m33, self.m34) = (m31, m32, m33, m34)
        (self.m41, self.m42, self.m43, self.m44) = (m41, m42, m43, m44)
    }

    private var rows: [SIMD4<Double>] {
        [SIMD4(m11, m12, m13, m14), SIMD4(m21, m22, m23, m24),
         SIMD4(m31, m32, m33, m34), SIMD4(m41, m42, m43, m44)]
    }

    private init(_ rows: [SIMD4<Double>]) {
        self.init(m11: rows[0].x, m12: rows[0].y, m13: rows[0].z, m14: rows[0].w,
                  m21: rows[1].x, m22: rows[1].y, m23: rows[1].z, m24: rows[1].w,
                  m31: rows[2].x, m32: rows[2].y, m33: rows[2].z, m34: rows[2].w,
                  m41: rows[3].x, m42: rows[3].y, m43: rows[3].z, m44: rows[3].w)
    }

    fileprivate func concatenating(_ next: CATransform3D) -> CATransform3D {
        let right = next.rows
        return CATransform3D(rows.map { row in
            row.x * right[0] + row.y * right[1] + row.z * right[2] + row.w * right[3]
        })
    }

    var isFinite: Bool { rows.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.w.isFinite } }

    /// An affine image of the layer's z=0 plane. A varying homogeneous divisor
    /// needs projective sampling and cannot be sent to the affine rasterizer.
    var planarAffine: CGAffineTransform? {
        guard isFinite, m14 == 0, m24 == 0, m44 != 0 else { return nil }
        return CGAffineTransform(a: m11 / m44, b: m12 / m44, c: m21 / m44, d: m22 / m44,
                                 tx: m41 / m44, ty: m42 / m44)
    }

    func animated(toward next: CATransform3D, progress: Double) -> CATransform3D {
        guard CATransform3DIsAffine(self), CATransform3DIsAffine(next),
              let start = AffineComponents(CATransform3DGetAffineTransform(self)),
              let end = AffineComponents(CATransform3DGetAffineTransform(next)) else {
            return CATransform3D(zip(rows, next.rows).map { $0 + ($1 - $0) * progress })
        }
        return CATransform3DMakeAffineTransform(start.animated(toward: end, progress: progress))
    }
}

private struct AffineComponents {
    let scaleX, scaleY, shear, angle, x, y: CGFloat

    init?(_ value: CGAffineTransform) {
        scaleX = hypot(value.a, value.b)
        guard scaleX > 0 else { return nil }
        scaleY = (value.a * value.d - value.b * value.c) / scaleX
        shear = (value.a * value.c + value.b * value.d) / scaleX
        angle = atan2(value.b, value.a)
        (x, y) = (value.tx, value.ty)
    }

    func animated(toward next: Self, progress: CGFloat) -> CGAffineTransform {
        func mix(_ from: CGFloat, _ to: CGFloat) -> CGFloat { from + (to - from) * progress }
        let turn = atan2(sin(next.angle - angle), cos(next.angle - angle))
        let a = angle + turn * progress
        let sine = sin(a), cosine = cos(a)
        let sx = mix(scaleX, next.scaleX), sy = mix(scaleY, next.scaleY), skew = mix(shear, next.shear)
        return CGAffineTransform(a: sx * cosine, b: sx * sine,
                                 c: skew * cosine - sy * sine, d: skew * sine + sy * cosine,
                                 tx: mix(x, next.x), ty: mix(y, next.y))
    }
}

public let CATransform3DIdentity = CATransform3D(m11: 1, m12: 0, m13: 0, m14: 0,
                                               m21: 0, m22: 1, m23: 0, m24: 0,
                                               m31: 0, m32: 0, m33: 1, m34: 0,
                                               m41: 0, m42: 0, m43: 0, m44: 1)

public func CATransform3DMakeTranslation(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D {
    var result = CATransform3DIdentity
    (result.m41, result.m42, result.m43) = (x, y, z)
    return result
}

public func CATransform3DMakeScale(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D {
    var result = CATransform3DIdentity
    (result.m11, result.m22, result.m33) = (x, y, z)
    return result
}

public func CATransform3DMakeRotation(_ angle: CGFloat, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D {
    let length = hypot(hypot(x, y), z)
    guard length > 0 else { return CATransform3DIdentity }
    let (x, y, z) = (x / length, y / length, z / length)
    let c = cos(angle), s = sin(angle), t = 1 - c
    return CATransform3D(m11: t * x * x + c, m12: t * x * y + s * z, m13: t * x * z - s * y, m14: 0,
                         m21: t * x * y - s * z, m22: t * y * y + c, m23: t * y * z + s * x, m24: 0,
                         m31: t * x * z + s * y, m32: t * y * z - s * x, m33: t * z * z + c, m34: 0,
                         m41: 0, m42: 0, m43: 0, m44: 1)
}

public func CATransform3DConcat(_ first: CATransform3D, _ second: CATransform3D) -> CATransform3D {
    first.concatenating(second)
}

public func CATransform3DTranslate(_ transform: CATransform3D, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D {
    CATransform3DConcat(CATransform3DMakeTranslation(x, y, z), transform)
}

public func CATransform3DScale(_ transform: CATransform3D, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D {
    CATransform3DConcat(CATransform3DMakeScale(x, y, z), transform)
}

public func CATransform3DRotate(_ transform: CATransform3D, _ angle: CGFloat, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CATransform3D {
    CATransform3DConcat(CATransform3DMakeRotation(angle, x, y, z), transform)
}

public func CATransform3DMakeAffineTransform(_ value: CGAffineTransform) -> CATransform3D {
    CATransform3D(m11: value.a, m12: value.b, m13: 0, m14: 0,
                  m21: value.c, m22: value.d, m23: 0, m24: 0,
                  m31: 0, m32: 0, m33: 1, m34: 0,
                  m41: value.tx, m42: value.ty, m43: 0, m44: 1)
}

public func CATransform3DGetAffineTransform(_ value: CATransform3D) -> CGAffineTransform {
    CGAffineTransform(a: value.m11, b: value.m12, c: value.m21, d: value.m22, tx: value.m41, ty: value.m42)
}

public func CATransform3DIsAffine(_ value: CATransform3D) -> Bool {
    value.m13 == 0 && value.m14 == 0 && value.m23 == 0 && value.m24 == 0 &&
    value.m31 == 0 && value.m32 == 0 && value.m33 == 1 && value.m34 == 0 &&
    value.m43 == 0 && value.m44 == 1
}

public func CATransform3DIsIdentity(_ value: CATransform3D) -> Bool { value == CATransform3DIdentity }
public func CATransform3DEqualToTransform(_ first: CATransform3D, _ second: CATransform3D) -> Bool { first == second }
