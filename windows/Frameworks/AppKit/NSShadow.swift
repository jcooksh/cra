import Foundation

open class NSShadow: NSObject, NSCopying {
    public var shadowOffset = NSSize.zero { didSet { changed?() } }
    public var shadowBlurRadius: CGFloat = 0 { didSet { changed?() } }
    public var shadowColor: NSColor? = NSColor(white: 0, alpha: 1.0 / 3) { didSet { changed?() } }
    var changed: (() -> Void)?

    public func copy(with zone: NSZone? = nil) -> Any {
        let shadow = NSShadow()
        shadow.shadowOffset = shadowOffset
        shadow.shadowBlurRadius = shadowBlurRadius
        shadow.shadowColor = shadowColor
        return shadow
    }

    open func set() {
        guard let graphics = NSGraphicsContext.current else { return }
        let scale = graphics.backingScale
        graphics.cgContext.setShadow(offset: NSSize(width: shadowOffset.width * scale, height: shadowOffset.height * scale),
                                     blur: shadowBlurRadius * scale, color: shadowColor?.cgColor)
    }
}
