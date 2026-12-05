import AppKit
import Foundation

public struct PopoverView<Content: View, Presentation: View>: View {
    let content: Content
    let isPresented: Binding<Bool>
    let arrowEdge: Edge?
    let presentation: () -> Presentation

    public var body: Never { fatalError("PopoverView is rendered by its host") }
}

public extension View {
    func popover<Presentation: View>(isPresented: Binding<Bool>, arrowEdge: Edge? = nil,
                                     @ViewBuilder content: @escaping () -> Presentation) -> PopoverView<Self, Presentation> {
        PopoverView(content: self, isPresented: isPresented, arrowEdge: arrowEdge, presentation: content)
    }
}

struct HostedPopoverRequest {
    let isPresented: Binding<Bool>
    let edge: NSRectEdge
    let makeController: @MainActor () -> NSViewController
    let updateController: @MainActor (NSViewController) -> Void
}

struct InheritedPopoverEnvironment<Content: View>: View {
    let content: Content
    let environment: EnvironmentValues

    var body: Never { fatalError("InheritedPopoverEnvironment is rendered by its host") }
}

@MainActor final class HostingPopover: NSPopoverDelegate {
    weak var anchor: NSView?
    var request: HostedPopoverRequest?
    private var popover: NSPopover?
    private var closingFromBinding = false
    private var updatePending = false

    func update() {
        guard let request, request.isPresented.wrappedValue, anchor?.window != nil else {
            closingFromBinding = true
            popover?.close()
            return
        }
        if let popover {
            if let controller = popover.contentViewController, !closingFromBinding {
                request.updateController(controller)
            }
            return
        }
        guard !updatePending else { return }
        updatePending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.updatePending = false
            self.openIfRequested()
        }
    }

    private func openIfRequested() {
        guard popover == nil, let request, request.isPresented.wrappedValue,
              let anchor, let window = anchor.window, window.isVisible else { return }
        window.contentView?.layoutSubtreeIfNeeded()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = request.makeController()
        self.popover = popover
        closingFromBinding = false
        popover.show(relativeTo: .zero, of: anchor, preferredEdge: request.edge)
        if !popover.isShown { self.popover = nil }
    }

    func popoverDidClose(_ notification: Notification) {
        guard (notification.object as? NSPopover) === popover else { return }
        popover = nil
        let shouldReopen = closingFromBinding
        closingFromBinding = false
        if shouldReopen { update() }
        else if let binding = request?.isPresented, binding.wrappedValue { binding.wrappedValue = false }
    }
}
