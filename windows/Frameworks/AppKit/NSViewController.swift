import Foundation

open class NSViewController: NSObject {
    public let view: NSView
    open var preferredContentSize: NSSize = .zero

    public init(view: NSView) {
        self.view = view
        super.init()
    }
}
