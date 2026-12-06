import AppKit
import Foundation

public struct Slider<Label: View, ValueLabel: View>: View {
    private let value: Binding<Double>
    private let bounds: ClosedRange<Double>
    private let step: Double?
    private let label: Label
    private let onEditingChanged: (Bool) -> Void

    private init(normalized value: Binding<Double>, bounds: ClosedRange<Double>, step: Double?,
                 label: Label, onEditingChanged: @escaping (Bool) -> Void) {
        self.value = value
        self.bounds = bounds
        self.step = step
        self.label = label
        self.onEditingChanged = onEditingChanged
    }

    public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V> = 0...1,
                                        onEditingChanged: @escaping (Bool) -> Void = { _ in })
    where Label == EmptyView, ValueLabel == EmptyView {
        self.init(
            normalized: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = V($0) }),
            bounds: Double(bounds.lowerBound)...Double(bounds.upperBound),
            step: nil,
            label: EmptyView(),
            onEditingChanged: onEditingChanged
        )
    }

    public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V> = 0...1,
                                        step: V.Stride,
                                        onEditingChanged: @escaping (Bool) -> Void = { _ in })
    where V.Stride: BinaryFloatingPoint, Label == EmptyView, ValueLabel == EmptyView {
        self.init(
            normalized: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = V($0) }),
            bounds: Double(bounds.lowerBound)...Double(bounds.upperBound),
            step: Double(step),
            label: EmptyView(),
            onEditingChanged: onEditingChanged
        )
    }

    public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V> = 0...1,
                                        @ViewBuilder label: () -> Label,
                                        onEditingChanged: @escaping (Bool) -> Void = { _ in })
    where ValueLabel == EmptyView {
        self.init(
            normalized: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = V($0) }),
            bounds: Double(bounds.lowerBound)...Double(bounds.upperBound),
            step: nil,
            label: label(),
            onEditingChanged: onEditingChanged
        )
    }

    public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V> = 0...1,
                                        step: V.Stride,
                                        @ViewBuilder label: () -> Label,
                                        onEditingChanged: @escaping (Bool) -> Void = { _ in })
    where V.Stride: BinaryFloatingPoint, ValueLabel == EmptyView {
        self.init(
            normalized: Binding(get: { Double(value.wrappedValue) }, set: { value.wrappedValue = V($0) }),
            bounds: Double(bounds.lowerBound)...Double(bounds.upperBound),
            step: Double(step),
            label: label(),
            onEditingChanged: onEditingChanged
        )
    }

    private func clamped(_ raw: Double) -> Double {
        let bounded = min(bounds.upperBound, max(bounds.lowerBound, raw))
        guard let step, step.isFinite, step > 0 else { return bounded }
        let steps = ((bounded - bounds.lowerBound) / step).rounded()
        return min(bounds.upperBound, max(bounds.lowerBound, bounds.lowerBound + steps * step))
    }

    private var fraction: CGFloat {
        let span = bounds.upperBound - bounds.lowerBound
        guard span.isFinite, span > 0 else { return 0 }
        let normalized = (value.wrappedValue - bounds.lowerBound) / span
        return CGFloat(min(1, max(0, normalized)))
    }

    public var body: some View {
        GeometryReader { geo in
            let width = max(16, geo.size.width)
            let thumbSize: CGFloat = 14
            let travel = max(1, width - thumbSize)
            let x = thumbSize / 2 + travel * fraction
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.16))
                    .frame(height: 4)
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: max(4, x), height: 4)
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.75))
                    .frame(width: thumbSize, height: thumbSize)
                    .offset(x: x - thumbSize / 2)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        onEditingChanged(true)
                        let ratio = Double(min(1, max(0, (drag.location.x - thumbSize / 2) / travel)))
                        value.wrappedValue = clamped(bounds.lowerBound + ratio * (bounds.upperBound - bounds.lowerBound))
                    }
                    .onEnded { _ in
                        onEditingChanged(false)
                    }
            )
        }
        .frame(height: 20)
    }
}

public struct TextEditor: View {
    private let text: Binding<String>

    public init(text: Binding<String>) {
        self.text = text
    }

    public var body: some View {
        TextField("", text: text)
            .textFieldStyle(.roundedBorder)
    }
}

public struct Link<Label: View>: View {
    private let destination: URL
    private let label: Label

    public init(destination: URL, @ViewBuilder label: () -> Label) {
        self.destination = destination
        self.label = label()
    }

    public var body: some View {
        Button(action: { NSWorkspace.shared.open(destination) }, label: { label })
            .buttonStyle(.link)
    }
}

public extension Link where Label == Text {
    init(_ title: String, destination: URL) {
        self.init(destination: destination) { Text(title) }
    }
}

public protocol Transferable {}
extension URL: Transferable {}
extension String: Transferable {}
extension Data: Transferable {}
extension Image: Transferable {}

public struct SharePreview<ImageContent, IconContent> {
    public let title: String

    public init(_ title: String) where ImageContent == Never, IconContent == Never {
        self.title = title
    }

    public init(_ title: String, image: ImageContent) where IconContent == Never {
        self.title = title
    }

    public init(_ title: String, icon: IconContent) where ImageContent == Never {
        self.title = title
    }

    public init(_ title: String, image: ImageContent, icon: IconContent) {
        self.title = title
    }
}

public struct ShareLink<Data, PreviewImage, PreviewIcon, Label: View>: View {
    private let label: Label
    private let onShare: () -> Void

    @MainActor
    private static func copyShareItem<T>(_ item: T, message: Text?) {
        if let url = item as? URL {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(url.absoluteString, forType: .string)
        } else if let text = item as? String {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        } else if let message {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(message.string, forType: .string)
        }
    }

    public init<T: Transferable>(item: T, subject: Text? = nil, message: Text? = nil,
                                 @ViewBuilder label: () -> Label)
    where Data == CollectionOfOne<T>, PreviewImage == Never, PreviewIcon == Never {
        self.label = label()
        self.onShare = { MainActor.assumeIsolated { Self.copyShareItem(item, message: message) } }
    }

    public init<T: Transferable>(item: T, subject: Text? = nil, message: Text? = nil,
                                 preview: SharePreview<PreviewImage, PreviewIcon>,
                                 @ViewBuilder label: () -> Label)
    where Data == CollectionOfOne<T> {
        self.label = label()
        self.onShare = { MainActor.assumeIsolated { Self.copyShareItem(item, message: message) } }
    }

    public init<T: Transferable>(_ title: String, item: T, subject: Text? = nil, message: Text? = nil)
    where Data == CollectionOfOne<T>, PreviewImage == Never, PreviewIcon == Never, Label == Text {
        self.label = Text(title)
        self.onShare = { MainActor.assumeIsolated { Self.copyShareItem(item, message: message) } }
    }

    public var body: some View {
        Button(action: onShare, label: { label })
    }
}

public struct AlertView<Content: View, Actions: View, Message: View>: View {
    let content: Content
    let title: String
    let isPresented: Binding<Bool>
    let actions: () -> Actions
    let message: () -> Message

    public var body: some View {
        content.sheet(isPresented: isPresented) {
            VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.headline)
                message()
                HStack(spacing: 8) {
                    Spacer()
                    actions()
                }
            }
            .padding(20)
            .frame(minWidth: 280)
        }
    }
}

public extension View {
    func alert<A: View, M: View>(_ title: String, isPresented: Binding<Bool>,
                                 @ViewBuilder actions: @escaping () -> A,
                                 @ViewBuilder message: @escaping () -> M) -> AlertView<Self, A, M> {
        AlertView(content: self, title: title, isPresented: isPresented, actions: actions, message: message)
    }

    func alert<A: View>(_ title: String, isPresented: Binding<Bool>,
                        @ViewBuilder actions: @escaping () -> A) -> AlertView<Self, A, EmptyView> {
        AlertView(content: self, title: title, isPresented: isPresented, actions: actions, message: { EmptyView() })
    }
}
