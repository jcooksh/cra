import CoreGraphics
import Foundation

struct LayerShadowStyle: Equatable {
    let color: CGColor
    let offset: CGSize
    let radius: CGFloat

    init?(_ layer: CALayer) {
        guard layer.shadowOpacity.isFinite, layer.shadowOpacity > 0,
              let color = layer.shadowColor, color.alpha > 0,
              layer.shadowRadius.isFinite, layer.shadowOffset.width.isFinite,
              layer.shadowOffset.height.isFinite else { return nil }
        self.color = CGColor(red: color.red, green: color.green, blue: color.blue,
                             alpha: color.alpha * CGFloat(min(1, layer.shadowOpacity)))
        offset = layer.shadowOffset
        radius = max(0, layer.shadowRadius)
    }

    func projection(of source: CGRect) -> CGRect {
        guard !source.isEmpty else { return .null }
        let padding = min(radius, 64) * 3 + 2
        return source.offsetBy(dx: offset.width, dy: offset.height)
            .insetBy(dx: -padding, dy: -padding)
    }
}

struct LayerShadowRaster {
    let style: LayerShadowStyle
    let rect: CGRect
    let scale: CGFloat
    let flipped: Bool
    let image: CGImage
}

extension CALayer {
    var hasShadow: Bool { LayerShadowStyle(self) != nil }

    var hasShadowInTree: Bool {
        !isHidden && (hasShadow || sublayers?.contains { $0.hasShadowInTree } == true)
    }
}
