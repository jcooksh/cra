import AppKit

public struct SheetView<Content: View, Presentation: View>: View {
    let content: Content
    let isPresented: Binding<Bool>
    let onDismiss: (() -> Void)?
    let presentation: () -> Presentation

    public var body: Never { fatalError("SheetView is rendered by its host") }
}

public extension View {
    func sheet<Presentation: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
                                  @ViewBuilder content: @escaping () -> Presentation) -> SheetView<Self, Presentation> {
        SheetView(content: self, isPresented: isPresented, onDismiss: onDismiss, presentation: content)
    }
}

struct HostedSheetRequest {
    let id: [HostedPosition]
    let isPresented: Binding<Bool>
    let onDismiss: (() -> Void)?
    let makeController: @MainActor () -> NSViewController
    let updateController: @MainActor (NSViewController) -> Void
}

// A sheet has a fresh host and a new DismissAction. Carry the presenting
// scope's observable objects into it before evaluating its first body.
struct InheritedSheetEnvironment<Content: View>: View {
    let content: Content
    let objects: [ObjectIdentifier: AnyObject]

    var body: Never { fatalError("Inherited sheet environment is rendered by its host") }
}
