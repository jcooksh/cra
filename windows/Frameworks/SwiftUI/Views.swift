@_exported import AppKit
@_exported import Foundation
import CraDrawing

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
    fileprivate let content: Content?
    public var body: Never { fatalError("OptionalView is rendered by the host") }
}

public struct Image: View {
    public enum Interpolation: Int32 {
        case none, low, medium, high
    }

    fileprivate let image: NSImage
    fileprivate var stretches = false
    fileprivate var sampling = Interpolation.medium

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
    fileprivate enum Modifier {
        case frame(width: CGFloat?, height: CGFloat?)
        case accessibilityLabel(String)
    }

    fileprivate let content: Content
    fileprivate let modifier: Modifier
    public var body: Never { fatalError("ModifiedView is rendered by the host") }
}

public extension View {
    func frame(width: CGFloat? = nil, height: CGFloat? = nil) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .frame(width: width, height: height))
    }

    func accessibilityLabel(_ label: String) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .accessibilityLabel(label))
    }
}

private struct ImageDrawing {
    let image: Image
    var width: CGFloat?
    var height: CGFloat?
    var label: String?
}

private protocol ImageDrawingView {
    var drawing: ImageDrawing? { get }
}

extension OptionalView: ImageDrawingView {
    fileprivate var drawing: ImageDrawing? { content?.imageDrawing }
}

extension Image: ImageDrawingView {
    fileprivate var drawing: ImageDrawing? { ImageDrawing(image: self) }
}

extension ModifiedView: ImageDrawingView {
    fileprivate var drawing: ImageDrawing? {
        guard var drawing = content.imageDrawing else { return nil }
        switch modifier {
        case .frame(let width, let height):
            drawing.width = width ?? drawing.width
            drawing.height = height ?? drawing.height
        case .accessibilityLabel(let label):
            drawing.label = label
        }
        return drawing
    }
}

private extension View {
    var imageDrawing: ImageDrawing? {
        if let image = self as? any ImageDrawingView { return image.drawing }
        return body.imageDrawing
    }
}

public enum WindowsSwiftUI {
    /// Paints at a device-pixel origin. The scale converts the view's frame from
    /// logical points into device pixels and defaults to one.
    @discardableResult
    public static func draw<Content: View>(_ view: Content, in dc: UnsafeMutableRawPointer, x: Int32, y: Int32,
                                          scale: Double = 1) -> Bool {
        guard scale.isFinite, scale > 0, let drawing = view.imageDrawing else { return false }
        func pixels(_ value: CGFloat?) -> Int32? {
            guard let value else { return -1 }
            let result = (Double(value) * scale).rounded()
            guard result.isFinite, result >= 0, result <= Double(Int32.max) else { return nil }
            return Int32(result)
        }
        guard let url = drawing.image.image.sourceURL,
              let width = pixels(drawing.width), let height = pixels(drawing.height) else { return false }
        return url.withUnsafeFileSystemRepresentation { path in
            guard let path else { return false }
            let name = Array(String(cString: path).utf16) + [0]
            return name.withUnsafeBufferPointer {
                craDrawImage(dc, $0.baseAddress, x, y, width, height,
                             drawing.image.stretches ? 1 : 0, drawing.image.sampling.rawValue) != 0
            }
        }
    }

    /// The image label provided by the same source view, for native accessibility.
    public static func accessibilityLabel<Content: View>(of view: Content) -> String? {
        view.imageDrawing?.label
    }
}
