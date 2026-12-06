import Foundation

open class NSViewController: NSObject {
    private var loadedView: NSView?
    open var preferredContentSize: NSSize = .zero

    public override init() { super.init() }

    public init(view: NSView) {
        loadedView = view
        super.init()
    }

    open var isViewLoaded: Bool { loadedView != nil }

    open var view: NSView {
        get {
            if let loadedView { return loadedView }
            MainActor.assumeIsolated { loadView() }
            guard let loadedView else { preconditionFailure("NSViewController.loadView() must assign a view") }
            return loadedView
        }
        set { loadedView = newValue }
    }

    @MainActor open func loadView() { view = NSView(frame: .zero) }
}
