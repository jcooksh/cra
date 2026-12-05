import Foundation

@MainActor
open class NSWindowController: NSObject {
    private var controlledWindow: NSWindow?

    open var window: NSWindow? {
        get { controlledWindow }
        set { setWindow(newValue) }
    }

    public init(window: NSWindow?) {
        super.init()
        setWindow(window)
    }

    open func showWindow(_ sender: Any?) {
        window?.makeKeyAndOrderFront(sender)
    }

    open func close() {
        window?.close()
    }

    private func setWindow(_ newWindow: NSWindow?) {
        guard controlledWindow !== newWindow else { return }
        if controlledWindow?.windowController === self { controlledWindow?.windowController = nil }
        newWindow?.windowController?.setWindow(nil)
        controlledWindow = newWindow
        newWindow?.windowController = self
        newWindow?.isReleasedWhenClosed = false
    }
}
