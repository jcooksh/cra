import Foundation

public func NSSelectorFromString(_ name: String) -> Selector { Selector(name) }
public func NSStringFromSelector(_ selector: Selector) -> String { selector.name ?? "" }

@preconcurrency @MainActor
open class NSResponder: NSObject {
    @MainActor open func acceptsAction(named name: String) -> Bool { false }
    @MainActor open func performAction(named name: String, sender: AnyObject?) -> Bool { false }
    @MainActor public func responds(to selector: Selector) -> Bool { selector.canDispatch(to: self, sender: nil) }
    @discardableResult
    open func tryToPerform(_ action: Selector, with object: Any?) -> Bool {
        let sender = object.map { $0 as AnyObject }
        if action.canDispatch(to: self, sender: sender) {
            return action.dispatch(to: self, sender: sender)
        }
        switch action.name {
        case "cancelOperation:":
            cancelOperation(object)
            return true
        case "selectAll:":
            selectAll(object)
            return true
        case "insertNewline:":
            insertNewline(object)
            return true
        case "insertNewlineIgnoringFieldEditor:":
            insertNewlineIgnoringFieldEditor(object)
            return true
        case "moveUp:":
            moveUp(object)
            return true
        case "moveDown:":
            moveDown(object)
            return true
        default:
            return nextResponder?.tryToPerform(action, with: object) ?? false
        }
    }
    @MainActor open var nextResponder: NSResponder? { nil }
    @MainActor open var acceptsFirstResponder: Bool { false }
    @MainActor open func becomeFirstResponder() -> Bool { true }
    @MainActor open func resignFirstResponder() -> Bool { true }

    open func mouseMoved(with event: NSEvent) {
        MainActor.assumeIsolated { nextResponder?.mouseMoved(with: event) }
    }

    open func mouseEntered(with event: NSEvent) {
        MainActor.assumeIsolated { nextResponder?.mouseEntered(with: event) }
    }

    open func mouseExited(with event: NSEvent) {
        MainActor.assumeIsolated { nextResponder?.mouseExited(with: event) }
    }

    @MainActor open func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
    @MainActor open func magnify(with event: NSEvent) { nextResponder?.magnify(with: event) }

    @MainActor open func keyDown(with event: NSEvent) { nextResponder?.keyDown(with: event) }
    @MainActor open func keyUp(with event: NSEvent) { nextResponder?.keyUp(with: event) }
    @MainActor open func flagsChanged(with event: NSEvent) { nextResponder?.flagsChanged(with: event) }
    @MainActor open func performKeyEquivalent(with event: NSEvent) -> Bool { false }
    @MainActor open func cancelOperation(_ sender: Any?) { nextResponder?.cancelOperation(sender) }
    @MainActor open func selectAll(_ sender: Any?) { nextResponder?.selectAll(sender) }
    @MainActor open func insertNewline(_ sender: Any?) { nextResponder?.insertNewline(sender) }
    @MainActor open func insertNewlineIgnoringFieldEditor(_ sender: Any?) { nextResponder?.insertNewlineIgnoringFieldEditor(sender) }
    @MainActor open func moveUp(_ sender: Any?) { nextResponder?.moveUp(sender) }
    @MainActor open func moveDown(_ sender: Any?) { nextResponder?.moveDown(sender) }
}
