import Foundation

@MainActor
open class NSGestureRecognizer: NSObject {
    public weak var target: AnyObject?
    public var action: Selector?
    public internal(set) weak var view: NSView?
    public var isEnabled = true

    public init(target: AnyObject?, action: Selector?) {
        self.target = target
        self.action = action
        super.init()
    }

    public override convenience init() {
        self.init(target: nil, action: nil)
    }

    open func location(in view: NSView?) -> NSPoint {
        guard let hostWindow = self.view?.window else { return .zero }
        let windowPoint = hostWindow.convertPoint(fromScreen: NSEvent.mouseLocation)
        return view?.convert(windowPoint, from: nil) ?? windowPoint
    }
}

@MainActor
open class NSClickGestureRecognizer: NSGestureRecognizer {
    public var numberOfClicksRequired = 1
    public var buttonMask = 1
}
