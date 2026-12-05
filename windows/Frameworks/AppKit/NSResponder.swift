import Foundation

open class NSResponder: NSObject {
    @MainActor open var nextResponder: NSResponder? { nil }
    @MainActor open var acceptsFirstResponder: Bool { false }
    @MainActor open func becomeFirstResponder() -> Bool { true }
    @MainActor open func resignFirstResponder() -> Bool { true }

    @MainActor open func keyDown(with event: NSEvent) { nextResponder?.keyDown(with: event) }
    @MainActor open func keyUp(with event: NSEvent) { nextResponder?.keyUp(with: event) }
    @MainActor open func flagsChanged(with event: NSEvent) { nextResponder?.flagsChanged(with: event) }
    @MainActor open func performKeyEquivalent(with event: NSEvent) -> Bool { false }
    @MainActor open func cancelOperation(_ sender: Any?) { nextResponder?.cancelOperation(sender) }
}
