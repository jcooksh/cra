open class NSPanel: NSWindow {
    open override var canBecomeMain: Bool { false }

    open var isFloatingPanel = false {
        didSet { level = isFloatingPanel ? .floating : .normal }
    }

    open var becomesKeyOnlyIfNeeded = false {
        didSet { platformHost?.configure(panel: self) }
    }

    public override init(contentRect: NSRect, styleMask: StyleMask, backing: NSBackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: styleMask, backing: backing, defer: flag)
        isReleasedWhenClosed = false
        hidesOnDeactivate = true
    }
}
