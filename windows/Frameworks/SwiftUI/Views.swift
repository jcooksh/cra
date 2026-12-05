@_exported import AppKit
@_exported import Foundation
import CraDrawing
import Observation

public protocol View {
    associatedtype Body: View
    @ViewBuilder var body: Body { get }
}

@resultBuilder
public enum ViewBuilder {
    public static func buildBlock<Content: View>(_ content: Content) -> Content { content }
    public static func buildOptional<Content: View>(_ content: Content?) -> OptionalView<Content> {
        OptionalView(content: content)
    }
}

extension Never: View {
    public var body: Never { self }
}

public struct OptionalView<Content: View>: View {
    let content: Content?
    public var body: Never { fatalError("OptionalView is rendered by the host") }
}

public struct Image: View {
    public enum Interpolation: Int32 {
        case none, low, medium, high
    }

    let image: NSImage
    var stretches = false
    var sampling = Interpolation.medium

    public init(nsImage: NSImage) { image = nsImage }
    public var body: Never { fatalError("Image is rendered by the host") }

    public func resizable() -> Image {
        var copy = self
        copy.stretches = true
        return copy
    }

    public func interpolation(_ value: Interpolation) -> Image {
        var copy = self
        copy.sampling = value
        return copy
    }
}

public struct ModifiedView<Content: View>: View {
    enum Modifier {
        case frame(width: CGFloat?, height: CGFloat?)
        case accessibilityLabel(String)
        case disabled(Bool)
    }

    let content: Content
    let modifier: Modifier
    public var body: Never { fatalError("ModifiedView is rendered by the host") }
}

public extension View {
    func frame(width: CGFloat? = nil, height: CGFloat? = nil) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .frame(width: width, height: height))
    }

    func accessibilityLabel(_ label: String) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .accessibilityLabel(label))
    }

    func disabled(_ disabled: Bool) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .disabled(disabled))
    }
}

public struct Font {
    let pointSize: CGFloat

    public static func system(size: CGFloat) -> Font { Font(pointSize: size) }
}

public struct Text: View {
    let string: String
    var nativeFont: NSFont?

    public init(_ string: String) { self.string = string }

    public var body: Never { fatalError("Text is rendered by its host") }

    public func font(_ font: Font?) -> Text {
        var result = self
        result.nativeFont = font.map { NSFont.systemFont(ofSize: $0.pointSize) }
        return result
    }
}

public struct Button<Label: View>: View {
    let label: Label
    let action: () -> Void
    public var body: Never { fatalError("Button is rendered by its host") }
}

public extension Button where Label == Text {
    init(_ title: String, action: @escaping () -> Void) {
        label = Text(title)
        self.action = action
    }
}

@propertyWrapper
public struct State<Value> {
    private final class Storage: Observable {
        private let observation = ObservationRegistrar()
        private var storedValue: Value

        init(_ value: Value) { storedValue = value }

        var value: Value {
            get {
                observation.access(self, keyPath: \.value)
                return storedValue
            }
            set {
                observation.withMutation(of: self, keyPath: \.value) { storedValue = newValue }
            }
        }
    }

    private let storage: Storage

    public init(wrappedValue: Value) { storage = Storage(wrappedValue) }

    public var wrappedValue: Value {
        get { storage.value }
        nonmutating set { storage.value = newValue }
    }
}

struct HostedPresentation {
    enum Content {
        case image(Image)
        case text(Text)
        case button(String, () -> Void)
    }
    let content: Content
    var width: CGFloat?
    var height: CGFloat?
    var label: String?
    var disabled = false
}

private protocol HostedView {
    var presentation: HostedPresentation? { get }
}

extension OptionalView: HostedView {
    fileprivate var presentation: HostedPresentation? { content?.hostedPresentation }
}

extension Image: HostedView {
    fileprivate var presentation: HostedPresentation? { HostedPresentation(content: .image(self)) }
}

extension Text: HostedView {
    fileprivate var presentation: HostedPresentation? { HostedPresentation(content: .text(self)) }
}

extension Button: HostedView {
    fileprivate var presentation: HostedPresentation? {
        guard let label = label as? Text else { return nil }
        return HostedPresentation(content: .button(label.string, action))
    }
}

extension ModifiedView: HostedView {
    fileprivate var presentation: HostedPresentation? {
        guard var presentation = content.hostedPresentation else { return nil }
        switch modifier {
        case .frame(let width, let height):
            presentation.width = width ?? presentation.width
            presentation.height = height ?? presentation.height
        case .accessibilityLabel(let label):
            presentation.label = label
        case .disabled(let disabled):
            presentation.disabled = presentation.disabled || disabled
        }
        return presentation
    }
}

extension View {
    var hostedPresentation: HostedPresentation? {
        if let leaf = self as? any HostedView { return leaf.presentation }
        guard Body.self != Never.self else { return nil }
        return body.hostedPresentation
    }
}

public enum WindowsSwiftUI {
    /// Paints at a device-pixel origin. The scale converts the view's frame from
    /// logical points into device pixels and defaults to one.
    @discardableResult
    public static func draw<Content: View>(_ view: Content, in dc: UnsafeMutableRawPointer, x: Int32, y: Int32,
                                          scale: Double = 1) -> Bool {
        guard scale.isFinite, scale > 0, let presentation = view.hostedPresentation,
              case .image(let image) = presentation.content else { return false }
        func pixels(_ value: CGFloat?) -> Int32? {
            guard let value else { return -1 }
            let result = (Double(value) * scale).rounded()
            guard result.isFinite, result >= 0, result <= Double(Int32.max) else { return nil }
            return Int32(result)
        }
        guard let url = image.image.sourceURL,
              let width = pixels(presentation.width), let height = pixels(presentation.height) else { return false }
        return url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            let name = Array(String(cString: path).utf16) + [0]
            return name.withUnsafeBufferPointer {
                craDrawImage(dc, $0.baseAddress, x, y, width, height,
                             image.stretches ? 1 : 0, image.sampling.rawValue) != 0
            }
        }
    }

    /// The image label provided by the same source view, for native accessibility.
    public static func accessibilityLabel<Content: View>(of view: Content) -> String? {
        view.hostedPresentation?.label
    }
}
