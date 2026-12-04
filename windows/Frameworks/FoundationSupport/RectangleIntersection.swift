#if os(Windows)
import Foundation

// The Windows Foundation implementation uses closed spans. Keep CoreGraphics'
// boundary rules in each compiled module without exporting a competing overload.
extension CGRect {
    func intersects(_ other: CGRect) -> Bool {
        func overlaps(_ minimum: CGFloat, _ maximum: CGFloat, _ otherMinimum: CGFloat, _ otherMaximum: CGFloat) -> Bool {
            if minimum == otherMinimum { return true }
            return minimum < otherMinimum ? otherMinimum < maximum : minimum < otherMaximum
        }

        return !isNull && !other.isNull &&
            overlaps(minX, maxX, other.minX, other.maxX) &&
            overlaps(minY, maxY, other.minY, other.maxY)
    }
}
#endif
