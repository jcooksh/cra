@_exported import AppKit
@_spi(WindowsHosting) import AppKit
@_exported import Foundation
@_exported import ImageIO
import CraDrawing
import Observation

@preconcurrency @MainActor
public protocol View {
    associatedtype Body: View
    @ViewBuilder var body: Body { get }
}

@preconcurrency @MainActor
public protocol ViewModifier {
    associatedtype Body: View
    typealias Content = ViewModifierContent<Self>
    @ViewBuilder func body(content: Content) -> Body
}

public struct ViewModifierContent<Modifier: ViewModifier>: View {
    fileprivate let resolve: (HostedIdentity) -> HostedPresentation?
    public var body: Never { fatalError("ViewModifier content is rendered by the host") }
}

private struct AppliedViewModifier<Modifier: ViewModifier>: View, HostedView {
    let modifier: Modifier
    let content: Modifier.Content

    var body: Never { fatalError("ViewModifier is rendered by the host") }

    func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        identity.bindProperties(of: modifier)
        return modifier.body(content: content).hostedPresentation(at: identity.child())
    }
}

extension View {
    public func modifier<M: ViewModifier>(_ modifier: M) -> some View {
        AppliedViewModifier(modifier: modifier, content: .init(resolve: hostedPresentation(at:)))
    }
}

@resultBuilder
public enum ViewBuilder {
    public static func buildBlock<Content: View>(_ content: Content) -> Content { content }
    public static func buildBlock() -> EmptyView { EmptyView() }
    public static func buildBlock<each Content: View>(_ content: repeat each Content) -> ViewList<repeat each Content> {
        ViewList(content: (repeat each content))
    }
    public static func buildEither<TrueContent: View, FalseContent: View>(
        first content: TrueContent
    ) -> ConditionalView<TrueContent, FalseContent> {
        ConditionalView(content: .first(content))
    }

    public static func buildEither<TrueContent: View, FalseContent: View>(
        second content: FalseContent
    ) -> ConditionalView<TrueContent, FalseContent> {
        ConditionalView(content: .second(content))
    }

    public static func buildOptional<Content: View>(_ content: Content?) -> OptionalView<Content> {
        OptionalView(content: content)
    }
}

extension Never: View {
    public var body: Never { self }
}

extension Optional: View where Wrapped: View {
    public var body: Never { fatalError("Optional is rendered by the host") }
}

public struct EmptyView: View {
    public init() {}
    public var body: Never { fatalError("EmptyView is rendered by the host") }
}

public struct ViewList<each Content: View>: View {
    let content: (repeat each Content)
    public var body: Never { fatalError("ViewList is rendered by the host") }
}

public struct Group<Content: View>: View {
    let content: Content

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public var body: Never { fatalError("Group is rendered by the host") }
}

public struct OptionalView<Content: View>: View {
    let content: Content?
    public var body: Never { fatalError("OptionalView is rendered by the host") }
}

public struct ConditionalView<TrueContent: View, FalseContent: View>: View {
    enum Content { case first(TrueContent), second(FalseContent) }
    let content: Content

    public var body: Never { fatalError("ConditionalView is rendered by the host") }
}

public struct ZStack<Content: View>: View {
    let alignment: Alignment
    let content: Content

    public init(alignment: Alignment = .center, @ViewBuilder content: () -> Content) {
        self.alignment = alignment
        self.content = content()
    }

    public var body: Never { fatalError("ZStack is rendered by its host") }
}

public struct BackgroundView<Content: View, Background: View>: View {
    let content: Content
    let background: Background

    public var body: Never { fatalError("BackgroundView is rendered by its host") }
}

public struct ClippedShapeView<Content: View, Bounds: Shape>: View {
    let content: Content
    let bounds: Bounds

    public var body: Never { fatalError("ClippedShapeView is rendered by its host") }
}

public struct OverlayView<Content: View, Overlay: View>: View {
    let content: Content
    let overlay: Overlay
    let alignment: Alignment

    public var body: Never { fatalError("OverlayView is rendered by its host") }
}

public struct MaskedView<Content: View, Mask: View>: View {
    let content: Content
    let mask: Mask
    let alignment: Alignment

    public var body: Never { fatalError("MaskedView is rendered by its host") }
}

public extension View {
    func mask<Mask: View>(_ mask: Mask) -> MaskedView<Self, Mask> { self.mask { mask } }

    func mask<Mask: View>(alignment: Alignment = .center, @ViewBuilder content: () -> Mask) -> MaskedView<Self, Mask> {
        MaskedView(content: self, mask: content(), alignment: alignment)
    }
}

public extension View {
    func background<Background: View>(_ background: Background) -> BackgroundView<Self, Background> {
        BackgroundView(content: self, background: background)
    }

    func background<Background: View>(@ViewBuilder content: () -> Background) -> BackgroundView<Self, Background> {
        background(content())
    }

    func background<Bounds: Shape>(_ color: Color, in shape: Bounds) -> BackgroundView<Self, ShapePaint<Bounds>> {
        background(shape.fill(color))
    }

    func clipShape<Bounds: Shape>(_ bounds: Bounds) -> ClippedShapeView<Self, Bounds> {
        ClippedShapeView(content: self, bounds: bounds)
    }

    func overlay<Overlay: View>(alignment: Alignment = .center, @ViewBuilder content: () -> Overlay) -> OverlayView<Self, Overlay> {
        OverlayView(content: self, overlay: content(), alignment: alignment)
    }

    func overlay<Overlay: View>(_ overlay: Overlay, alignment: Alignment = .center) -> OverlayView<Self, Overlay> {
        OverlayView(content: self, overlay: overlay, alignment: alignment)
    }
}

public struct ShadowView<Content: View>: View {
    let content: Content
    let color: Color
    let radius: CGFloat
    let offset: CGSize

    public var body: Never { fatalError("ShadowView is rendered by its host") }
}

public extension View {
    func shadow(color: Color = .black.opacity(0.33), radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> ShadowView<Self> {
        ShadowView(content: self, color: color, radius: radius, offset: CGSize(width: x, height: y))
    }
}

public struct AnyView: View {
    let render: (HostedIdentity) -> HostedPresentation?

    public init<Content: View>(_ content: Content) { render = { content.hostedPresentation(at: $0) } }

    public var body: Never { fatalError("AnyView is rendered by its host") }
}

public enum ContentMode { case fit, fill }

public struct Image: View {
    public enum Interpolation: Int32, Equatable, Sendable {
        case none, low, medium, high
    }

    public enum TemplateRenderingMode: Equatable, Sendable {
        case original, template
    }

    public enum ResizingMode: Equatable, Sendable {
        case tile, stretch
    }

    public struct SymbolRenderingMode: Equatable, Sendable {
        let kind: Int
        public static let monochrome = SymbolRenderingMode(kind: 0)
        public static let hierarchical = SymbolRenderingMode(kind: 1)
        public static let palette = SymbolRenderingMode(kind: 2)
        public static let multicolor = SymbolRenderingMode(kind: 3)
    }

    var image: NSImage?
    var foreground: HierarchicalShapeStyle?
    var imageForegroundColor: NSColor?
    var stretches = false
    var tiles = false
    var aspectMode: ContentMode?
    var sampling = Interpolation.medium
    var templateRenderingMode: TemplateRenderingMode?

    public init(nsImage: NSImage) { image = nsImage }

    public init(systemName: String) {
        image = NSImage(systemSymbolName: systemName, accessibilityDescription: nil)
    }

    public func font(_ font: Font?) -> Image {
        guard let font, let symbol = image?.withSymbolConfiguration(.init(pointSize: font.pointSize, weight: font.weight))
        else { return self }
        var copy = self
        copy.image = symbol
        return copy
    }

    public var body: Never { fatalError("Image is rendered by the host") }

    public func resizable(capInsets: EdgeInsets = EdgeInsets(), resizingMode: ResizingMode = .stretch) -> Image {
        var copy = self
        copy.stretches = true
        copy.tiles = resizingMode == .tile
        return copy
    }

    public func renderingMode(_ renderingMode: TemplateRenderingMode?) -> Image {
        var copy = self
        copy.templateRenderingMode = renderingMode
        if let renderingMode, let img = copy.image {
            img.isTemplate = renderingMode == .template
        }
        return copy
    }

    public func symbolRenderingMode(_ mode: SymbolRenderingMode?) -> Image {
        self
    }

    public func aspectRatio(contentMode: ContentMode) -> Image {
        var copy = self
        copy.aspectMode = contentMode
        return copy
    }

    public func scaledToFit() -> Image { aspectRatio(contentMode: .fit) }
    public func scaledToFill() -> Image { aspectRatio(contentMode: .fill) }

    public func interpolation(_ value: Interpolation) -> Image {
        var copy = self
        copy.sampling = value
        return copy
    }
}

public struct ModifiedView<Content: View>: View {
    enum Modifier {
        case frame(width: CGFloat?, height: CGFloat?, alignment: Alignment)
        case accessibilityLabel(String)
        case accessibilityValue(String)
        case accessibilityChildren(AccessibilityChildBehavior)
        case accessibilityTraits(AccessibilityTraits)
        case accessibilityAction(@MainActor () -> Void)
        case tap(count: Int, action: @MainActor () -> Void)
        case transition(AnyTransition)
        case accessibilityHidden(Bool)
        case disabled(Bool)
        case padding(Edge.Set, CGFloat)
        case paddingInsets(EdgeInsets)
        case fixedSize(horizontal: Bool, vertical: Bool)
        case keyboardShortcut(KeyboardShortcut)
        case onAppear(() -> Void)
        case onDisappear(() -> Void)
        case transaction((inout Transaction) -> Void)
        case environment(ObjectIdentifier, AnyObject)
        case environmentValue((inout EnvironmentValues) -> Void)
        case help(String)
        case scrollIndicators(ScrollIndicatorVisibility)
        case focused(HostedFocus)
        case tag(AnyHashable)
        case foreground(HierarchicalShapeStyle)
        case foregroundColor(Color)
        case controlSize(NSControl.ControlSize)
        case buttonStyle(borderless: Bool, custom: (@MainActor (ButtonStyleConfiguration) -> AnyView)?)
        case labelsHidden
        case menuStyle(MenuStyle)
        case menuIndicator(Visibility)
        case offset(CGPoint)
        case scale(CGFloat)
        case opacity(Double)
        case font(Font?)
        case lineLimit(Int?)
        case textSelection(Bool)
        case truncation(Text.TruncationMode)
        case underline(Bool)
        case lineSpacing(CGFloat)
        case onSubmit(() -> Void)
        case onHover((Bool) -> Void)
        case allowsHitTesting(Bool)
        case contentShape(@MainActor (CGRect) -> Path)
        case id(AnyHashable)
        case flexibleFrame(minWidth: CGFloat?, maxWidth: CGFloat?, minHeight: CGFloat?, maxHeight: CGFloat?, alignment: Alignment)
        case noop
    }

    // A chain of value-typed modifiers otherwise embeds every preceding view
    // inline. Swift copies those large generic values while walking a view body
    // and can exhaust the Windows UI thread's stack in a single settings pane.
    private indirect enum Storage { case modified(Content, Modifier) }
    private let storage: Storage

    init(content: Content, modifier: Modifier) {
        storage = .modified(content, modifier)
    }

    public var body: Never { fatalError("ModifiedView is rendered by the host") }
}

public extension View {
    func frame(width: CGFloat? = nil, height: CGFloat? = nil, alignment: Alignment = .center) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .frame(width: width, height: height, alignment: alignment))
    }

    func frame(minWidth: CGFloat? = nil, maxWidth: CGFloat? = nil, minHeight: CGFloat? = nil,
               maxHeight: CGFloat? = nil, alignment: Alignment = .center) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .flexibleFrame(minWidth: minWidth, maxWidth: maxWidth,
                                                             minHeight: minHeight, maxHeight: maxHeight, alignment: alignment))
    }

    func id<Value: Hashable>(_ value: Value) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .id(AnyHashable(value)))
    }

    func help(_ text: String) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .help(text))
    }

    func scrollIndicators(_ visibility: ScrollIndicatorVisibility) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .scrollIndicators(visibility))
    }

    func accessibilityHidden(_ hidden: Bool) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .accessibilityHidden(hidden))
    }

    func accessibilityLabel(_ label: String) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .accessibilityLabel(label))
    }

    func offset(x: CGFloat = 0, y: CGFloat = 0) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .offset(CGPoint(x: x, y: y)))
    }

    func scaleEffect(_ scale: CGFloat, anchor: UnitPoint = .center) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .scale(scale))
    }

    func opacity(_ opacity: Double) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .opacity(opacity))
    }

    func font(_ font: Font?) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .font(font))
    }

    func padding(_ length: CGFloat) -> ModifiedView<Self> { padding(.all, length) }

    func padding(_ insets: EdgeInsets) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .paddingInsets(insets))
    }

    func fixedSize(horizontal: Bool = true, vertical: Bool = true) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .fixedSize(horizontal: horizontal, vertical: vertical))
    }

    func keyboardShortcut(_ shortcut: KeyboardShortcut) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .keyboardShortcut(shortcut))
    }

    func keyboardShortcut(_ key: KeyEquivalent, modifiers: EventModifiers = .command) -> ModifiedView<Self> {
        keyboardShortcut(KeyboardShortcut(key, modifiers: modifiers))
    }

    func foregroundStyle(_ style: HierarchicalShapeStyle) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .foreground(style))
    }

    @_disfavoredOverload
    func foregroundStyle(_ color: Color) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .foregroundColor(color))
    }

    func foregroundStyle(_ primary: Color, _ secondary: Color) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .foregroundColor(primary))
    }

    @_disfavoredOverload
    func foregroundStyle<S1: ShapeStyle, S2: ShapeStyle>(_ primary: S1, _ secondary: S2) -> ModifiedView<Self> {
        if let color = primary as? Color {
            return ModifiedView(content: self, modifier: .foregroundColor(color))
        }
        if let style = primary as? HierarchicalShapeStyle {
            return ModifiedView(content: self, modifier: .foreground(style))
        }
        if let style = secondary as? HierarchicalShapeStyle {
            return ModifiedView(content: self, modifier: .foreground(style))
        }
        if let color = secondary as? Color {
            return ModifiedView(content: self, modifier: .foregroundColor(color))
        }
        return ModifiedView(content: self, modifier: .noop)
    }

    func foregroundColor(_ color: Color?) -> ModifiedView<Self> {
        if let color {
            return ModifiedView(content: self, modifier: .foregroundColor(color))
        }
        return ModifiedView(content: self, modifier: .noop)
    }

    func symbolRenderingMode(_ mode: Image.SymbolRenderingMode?) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func controlSize(_ size: NSControl.ControlSize) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .controlSize(size))
    }

    func buttonStyle<S: ButtonStyle>(_ style: S) -> ModifiedView<Self> {
        if style is PlainButtonStyle || style is BorderlessButtonStyle || style is LinkButtonStyle {
            return ModifiedView(content: self, modifier: .buttonStyle(borderless: true, custom: nil))
        }
        if style is DefaultButtonStyle || style is BorderedButtonStyle || style is BorderedProminentButtonStyle {
            return ModifiedView(content: self, modifier: .buttonStyle(borderless: false, custom: nil))
        }
        return ModifiedView(content: self, modifier: .buttonStyle(borderless: true, custom: { configuration in
            AnyView(StyledButtonBody(style: style, configuration: configuration))
        }))
    }

    func toggleStyle(_ style: CheckboxToggleStyle) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .noop)
    }

    func labelsHidden() -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .labelsHidden)
    }

    func tag<Value: Hashable>(_ value: Value) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .tag(AnyHashable(value)))
    }

    func onAppear(perform action: @escaping () -> Void) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .onAppear(action))
    }

    func onDisappear(perform action: (() -> Void)? = nil) -> ModifiedView<Self> {
        if let action {
            return ModifiedView(content: self, modifier: .onDisappear(action))
        }
        return ModifiedView(content: self, modifier: .noop)
    }

    func padding(_ edges: Edge.Set, _ length: CGFloat) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .padding(edges, length))
    }

    func disabled(_ disabled: Bool) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .disabled(disabled))
    }
}

public enum Edge {
    case top, leading, bottom, trailing

    public struct Set: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let top = Self(rawValue: 1)
        public static let leading = Self(rawValue: 2)
        public static let bottom = Self(rawValue: 4)
        public static let trailing = Self(rawValue: 8)
        public static let horizontal: Self = [.leading, .trailing]
        public static let vertical: Self = [.top, .bottom]
        public static let all: Self = [.horizontal, .vertical]
    }
}

public struct EdgeInsets: Equatable, Sendable {
    public var top: CGFloat
    public var leading: CGFloat
    public var bottom: CGFloat
    public var trailing: CGFloat

    public init(top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat) {
        self.top = top
        self.leading = leading
        self.bottom = bottom
        self.trailing = trailing
    }

    public init() {
        self.init(top: 0, leading: 0, bottom: 0, trailing: 0)
    }
}

public enum Alignment: Equatable, Sendable {
    case center, leading, trailing, top, topLeading, topTrailing, bottom, bottomLeading, bottomTrailing
}
public enum HorizontalAlignment: Equatable, Sendable { case leading, center, trailing }
public enum VerticalAlignment: Equatable, Sendable { case top, center, bottom, firstTextBaseline }

public struct HStack<Content: View>: View {
    let alignment: VerticalAlignment
    let spacing: CGFloat
    let content: Content

    public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.alignment = alignment
        self.spacing = spacing ?? 8
        self.content = content()
    }
    public var body: Never { fatalError("HStack is rendered by the host") }
}

public struct VStack<Content: View>: View {
    let alignment: HorizontalAlignment
    let spacing: CGFloat
    let content: Content

    public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.alignment = alignment
        self.spacing = spacing ?? 8
        self.content = content()
    }
    public var body: Never { fatalError("VStack is rendered by the host") }
}

public struct Spacer: View {
    let minLength: CGFloat
    public init(minLength: CGFloat? = nil) { self.minLength = max(0, minLength ?? 8) }
    public var body: Never { fatalError("Spacer is rendered by the host") }
}

public struct HierarchicalShapeStyle: Equatable, Sendable, ShapeStyle {
    enum Level: Equatable, Sendable { case primary, secondary, tertiary }
    let level: Level

    init(_ level: Level) {
        self.level = level
    }
}

public struct Font: Equatable, Sendable {
    public typealias Weight = NSFont.Weight
    public enum Design: Equatable, Sendable { case `default`, rounded, monospaced, serif }
    public enum TextStyle: Equatable, Sendable {
        case largeTitle, title, title2, title3, headline, subheadline, body, callout, footnote, caption, caption2

        var pointSize: CGFloat {
            switch self {
            case .largeTitle: return 26
            case .title: return 22
            case .title2: return 17
            case .title3: return 15
            case .headline: return 13
            case .subheadline: return 11
            case .body: return 13
            case .callout: return 12
            case .footnote: return 10
            case .caption: return 10
            case .caption2: return 10
            }
        }

        var defaultWeight: Weight {
            self == .headline ? .semibold : .regular
        }
    }

    let pointSize: CGFloat
    var weight: Weight = .regular
    var design: Design = .default

    var native: NSFont {
        switch design {
        case .monospaced: .monospacedSystemFont(ofSize: pointSize, weight: weight)
        case .serif: .serifSystemFont(ofSize: pointSize, weight: weight)
        case .default, .rounded: .systemFont(ofSize: pointSize, weight: weight)
        }
    }

    public func weight(_ weight: Weight) -> Font {
        Font(pointSize: pointSize, weight: weight, design: design)
    }

    public func bold() -> Font {
        weight(.bold)
    }

    public func italic() -> Font {
        self
    }

    public func monospaced() -> Font {
        Font(pointSize: pointSize, weight: weight, design: .monospaced)
    }

    public func monospacedDigit() -> Font {
        Font(pointSize: pointSize, weight: weight, design: .monospaced)
    }

    public static let largeTitle = Font(pointSize: 26)
    public static let title = Font(pointSize: 22)
    public static let title2 = Font(pointSize: 17)
    public static let title3 = Font(pointSize: 15)
    public static let headline = Font(pointSize: 13, weight: .semibold)
    public static let subheadline = Font(pointSize: 11)
    public static let body = Font(pointSize: 13)
    public static let callout = Font(pointSize: 12)
    public static let footnote = Font(pointSize: 10)
    public static let caption = Font(pointSize: 10)
    public static let caption2 = Font(pointSize: 10)

    public static func system(size: CGFloat, weight: Weight = .regular, design: Design = .default) -> Font {
        Font(pointSize: size, weight: weight, design: design)
    }

    public static func system(_ style: TextStyle, design: Design? = nil, weight: Weight? = nil) -> Font {
        Font(pointSize: style.pointSize, weight: weight ?? style.defaultWeight, design: design ?? .default)
    }
}

public struct Text: View {
    public enum TruncationMode {
        case head, middle, tail

        var native: NSLineBreakMode {
            switch self {
            case .head: .byTruncatingHead
            case .middle: .byTruncatingMiddle
            case .tail: .byTruncatingTail
            }
        }
    }

    var string: String
    var nativeFont: NSFont?
    var foreground: HierarchicalShapeStyle?
    var textForegroundColor: NSColor?
    var wraps = false
    var alignment = NSTextAlignment.left
    var paragraph: HostedParagraphStyle?
    var weight: NSFont.Weight?
    var selectable = false
    var underlined = false
    var struckThrough: Bool?
    var tracking: CGFloat?
    var truncation: TruncationMode?
    var monospacedDigits = false
    var fragments: [Text]?

    public init(_ string: String) { self.string = string }
    public init(verbatim content: String) { self.string = content }
    public init(_ attributedContent: AttributedString) { self.string = String(attributedContent.characters) }

    public var body: Never { fatalError("Text is rendered by its host") }

    public func foregroundStyle(_ style: HierarchicalShapeStyle) -> Text {
        var result = self
        result.foreground = style
        result.textForegroundColor = nil
        return result
    }

    @_disfavoredOverload
    public func foregroundStyle(_ color: Color) -> Text {
        var result = self
        result.textForegroundColor = color.native
        result.foreground = nil
        return result
    }

    public func foregroundColor(_ color: Color?) -> Text {
        var result = self
        result.textForegroundColor = color?.native
        if color != nil { result.foreground = nil }
        return result
    }

    public func bold() -> Text {
        fontWeight(.bold)
    }

    public func italic() -> Text {
        self
    }

    public func monospacedDigit() -> Text {
        var result = self
        result.monospacedDigits = true
        return result
    }

    public func underline(_ isActive: Bool = true, color: Color? = nil) -> Text {
        var result = self
        result.underlined = isActive
        return result
    }

    public func fontWeight(_ weight: Font.Weight?) -> Text {
        var result = self
        result.weight = weight
        return result
    }

    public func strikethrough(_ active: Bool = true) -> Text {
        var result = self
        result.struckThrough = active
        return result
    }

    public func tracking(_ spacing: CGFloat) -> Text {
        var result = self
        result.tracking = spacing
        return result
    }

    public func kerning(_ spacing: CGFloat) -> Text { tracking(spacing) }

    public static func + (lhs: Text, rhs: Text) -> Text {
        var joined = Text(lhs.string + rhs.string)
        joined.fragments = lhs.flattenedFragments + rhs.flattenedFragments
        return joined
    }

    var flattenedFragments: [Text] {
        guard let fragments else { return [self] }
        return fragments.map { piece in
            var fragment = piece
            fragment.nativeFont = nativeFont ?? piece.nativeFont
            fragment.textForegroundColor = textForegroundColor ?? piece.textForegroundColor
            fragment.foreground = foreground ?? piece.foreground
            fragment.weight = weight ?? piece.weight
            fragment.tracking = tracking ?? piece.tracking
            fragment.underlined = underlined || piece.underlined
            fragment.struckThrough = struckThrough ?? piece.struckThrough
            fragment.monospacedDigits = monospacedDigits || piece.monospacedDigits
            return fragment
        }
    }

    public func multilineTextAlignment(_ alignment: TextAlignment) -> Text {
        var copy = self
        copy.wraps = true
        copy.alignment = alignment.native
        return copy
    }

    public func font(_ font: Font?) -> Text {
        var result = self
        result.nativeFont = font?.native
        return result
    }
}

public enum TextAlignment {
    case leading, center, trailing

    var native: NSTextAlignment {
        switch self {
        case .leading: return .left
        case .center: return .center
        case .trailing: return .right
        }
    }
}

public struct ButtonStyleConfiguration {
    public struct Label: View {
        let content: AnyView
        public var body: some View { content }
    }

    public let role: ButtonRole?
    public let label: Label
    public let isPressed: Bool
}

@preconcurrency @MainActor
public protocol ButtonStyle {
    associatedtype Body: View
    typealias Configuration = ButtonStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}

private struct StyledButtonBody<Style: ButtonStyle>: View, HostedView {
    let style: Style
    let configuration: ButtonStyleConfiguration

    var body: Never { fatalError("StyledButtonBody is rendered by the host") }

    func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        identity.bindProperties(of: style)
        return style.makeBody(configuration: configuration).hostedPresentation(at: identity.child())
    }
}

public struct PlainButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { configuration.label }
}

public struct LinkButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { configuration.label }
}

public struct BorderlessButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { configuration.label }
}

public struct BorderedButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { configuration.label }
}

public struct BorderedProminentButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { configuration.label }
}

public struct DefaultButtonStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { configuration.label }
}

public extension ButtonStyle where Self == PlainButtonStyle {
    static var plain: PlainButtonStyle { PlainButtonStyle() }
}

public extension ButtonStyle where Self == LinkButtonStyle {
    static var link: LinkButtonStyle { LinkButtonStyle() }
}

public extension ButtonStyle where Self == BorderlessButtonStyle {
    static var borderless: BorderlessButtonStyle { BorderlessButtonStyle() }
}

public extension ButtonStyle where Self == BorderedButtonStyle {
    static var bordered: BorderedButtonStyle { BorderedButtonStyle() }
}

public extension ButtonStyle where Self == BorderedProminentButtonStyle {
    static var borderedProminent: BorderedProminentButtonStyle { BorderedProminentButtonStyle() }
}

public extension ButtonStyle where Self == DefaultButtonStyle {
    static var automatic: DefaultButtonStyle { DefaultButtonStyle() }
}

public struct TextField: View {
    var bordered = true
    var nativeFont: NSFont?
    var foregroundColor: NSColor?
    let title: String
    let text: Binding<String>
    let prompt: Text?

    public init(_ title: String, text: Binding<String>, prompt: Text? = nil) {
        self.title = title
        self.text = text
        self.prompt = prompt
    }

    public var body: Never { fatalError("TextField is rendered by its host") }
}

public struct RoundedBorderTextFieldStyle {
    public static var roundedBorder: Self { Self() }
}

public struct PlainTextFieldStyle {
    public static var plain: Self { Self() }
}

public extension TextField {
    func textFieldStyle(_ style: RoundedBorderTextFieldStyle) -> Self {
        var copy = self
        copy.bordered = true
        return copy
    }

    func textFieldStyle(_ style: PlainTextFieldStyle) -> Self {
        var copy = self
        copy.bordered = false
        return copy
    }
}

public enum ButtonRole: Equatable, Sendable { case cancel, destructive }

public struct KeyEquivalent: Equatable, Hashable, Sendable, ExpressibleByExtendedGraphemeClusterLiteral {
    public var character: Character

    public init(_ character: Character) {
        self.character = character
    }

    public init(extendedGraphemeClusterLiteral value: Character) {
        self.character = value
    }

    public static let upArrow = KeyEquivalent("\u{F700}")
    public static let downArrow = KeyEquivalent("\u{F701}")
    public static let leftArrow = KeyEquivalent("\u{F702}")
    public static let rightArrow = KeyEquivalent("\u{F703}")
    public static let clear = KeyEquivalent("\u{F739}")
    public static let delete = KeyEquivalent("\u{007F}")
    public static let deleteForward = KeyEquivalent("\u{F728}")
    public static let end = KeyEquivalent("\u{F72B}")
    public static let escape = KeyEquivalent("\u{001B}")
    public static let home = KeyEquivalent("\u{F729}")
    public static let pageDown = KeyEquivalent("\u{F72D}")
    public static let pageUp = KeyEquivalent("\u{F72C}")
    public static let `return` = KeyEquivalent("\r")
    public static let space = KeyEquivalent(" ")
    public static let tab = KeyEquivalent("\t")
}

public struct EventModifiers: OptionSet, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let capsLock = Self(rawValue: 1 << 0)
    public static let shift = Self(rawValue: 1 << 1)
    public static let control = Self(rawValue: 1 << 2)
    public static let option = Self(rawValue: 1 << 3)
    public static let command = Self(rawValue: 1 << 4)
    public static let numericPad = Self(rawValue: 1 << 5)
    public static let function = Self(rawValue: 1 << 6)
    public static let all: Self = [.capsLock, .shift, .control, .option, .command, .numericPad, .function]
}

public struct KeyboardShortcut: Equatable, Hashable, Sendable {
    public let key: KeyEquivalent
    public let modifiers: EventModifiers

    public init(_ key: KeyEquivalent, modifiers: EventModifiers = .command) {
        self.key = key
        self.modifiers = modifiers
    }

    public static let defaultAction = KeyboardShortcut(.return, modifiers: [])
    public static let cancelAction = KeyboardShortcut(.escape, modifiers: [])
}

@dynamicMemberLookup
@propertyWrapper
public struct Binding<Value> {
    private let get: () -> Value
    private let set: (Value) -> Void

    public init(get: @escaping () -> Value, set: @escaping (Value) -> Void) {
        self.get = get
        self.set = set
    }

    public var wrappedValue: Value {
        get { get() }
        nonmutating set { set(newValue) }
    }

    public var projectedValue: Self { self }

    public subscript<Member>(dynamicMember keyPath: WritableKeyPath<Value, Member>) -> Binding<Member> {
        Binding<Member>(
            get: { wrappedValue[keyPath: keyPath] },
            set: { wrappedValue[keyPath: keyPath] = $0 })
    }
}

public struct Toggle<Label: View>: View {
    var labelHidden = false
    let isOn: Binding<Bool>
    let label: Label

    public init(isOn: Binding<Bool>, @ViewBuilder label: () -> Label) {
        self.isOn = isOn
        self.label = label()
    }

    public var body: Never { fatalError("Toggle is rendered by the host") }
}

public extension Toggle where Label == Text {
    init(_ title: String, isOn: Binding<Bool>) { self.init(isOn: isOn) { Text(title) } }
}

public struct CheckboxToggleStyle {
    public static var checkbox: Self { Self() }
}

public extension Toggle {
    // The Windows host uses the standard checkbox for boolean rows.
    func toggleStyle(_ style: CheckboxToggleStyle) -> Self { self }

    func labelsHidden() -> Self {
        var copy = self
        copy.labelHidden = true
        return copy
    }
}

public struct ForEach<Data: RandomAccessCollection, ID: Hashable, Content: View>: View {
    let data: Data
    let id: KeyPath<Data.Element, ID>
    let content: (Data.Element) -> Content

    public init(_ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder content: @escaping (Data.Element) -> Content) {
        self.data = data
        self.id = id
        self.content = content
    }

    public var body: Never { fatalError("ForEach is rendered by the host") }
}

public extension ForEach where Data.Element: Identifiable, ID == Data.Element.ID {
    init(_ data: Data, @ViewBuilder content: @escaping (Data.Element) -> Content) {
        self.init(data, id: \.id, content: content)
    }
}

public extension ForEach where Data == Range<Int>, ID == Int {
    init(_ data: Range<Int>, @ViewBuilder content: @escaping (Int) -> Content) {
        self.init(data, id: \.self, content: content)
    }
}

public struct Button<Label: View>: View {
    let role: ButtonRole?
    let label: Label
    let action: () -> Void

    public init(role: ButtonRole? = nil, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.role = role
        self.label = label()
        self.action = action
    }

    public var body: Never { fatalError("Button is rendered by its host") }
}

public extension Button where Label == Text {
    init(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.role = role
        label = Text(title)
        self.action = action
    }
}

protocol HostedStateProperty {
    func bind(to context: HostingStateContext, key: HostingStateContext.Key)
}

final class HostingStateContext {
    struct Key: Hashable {
        let path: [HostedPosition]
        let view: ObjectIdentifier
        let field: Int
    }

    private var previous: [Key: Any] = [:]
    private var current: [Key: Any] = [:]
    private var visibleAppearances: Set<[HostedPosition]> = []
    private var appearances: [([HostedPosition], () -> Void)] = []
    private var visibleDisappearances: [[HostedPosition]: () -> Void] = [:]
    private var disappearances: [[HostedPosition]: () -> Void] = [:]
    private var changes: [() -> Void] = []
    private let animationLock = NSLock()
    private var pendingAnimationTransaction: HostedAnimationTransaction?
    private(set) var sheets: [HostedSheetRequest] = []

    private var notifications: [[HostedPosition]: (NotificationPublisher, (Notification) -> Void)] = [:]
    private var subscriptions: [[HostedPosition]: HostedNotificationSubscription] = [:]

    func receive(_ publisher: NotificationPublisher, at path: [HostedPosition], action: @escaping (Notification) -> Void) {
        notifications[path] = (publisher, action)
    }

    func updateSubscriptions(attached: Bool) {
        guard attached else {
            subscriptions.removeAll()
            return
        }
        subscriptions = subscriptions.filter { notifications[$0.key] != nil }
        for (path, (publisher, action)) in notifications {
            if let current = subscriptions[path], current.publisher.matches(publisher) {
                current.action = action
            } else {
                subscriptions[path] = HostedNotificationSubscription(publisher, action: action)
            }
        }
    }

    func present(_ sheet: HostedSheetRequest) { sheets.append(sheet) }

    func afterUpdate(_ action: @escaping () -> Void) { changes.append(action) }

    func recordAnimationTransaction(_ transaction: HostedAnimationTransaction) {
        animationLock.withLock { pendingAnimationTransaction = transaction }
    }

    func consumeAnimationTransaction() -> HostedAnimationTransaction? {
        animationLock.withLock {
            defer { pendingAnimationTransaction = nil }
            return pendingAnimationTransaction
        }
    }

    func reportChanges() {
        let actions = changes
        changes.removeAll(keepingCapacity: true)
        actions.forEach { $0() }
    }

    func onAppear(at path: [HostedPosition], _ action: @escaping () -> Void) {
        appearances.append((path, action))
    }

    func onDisappear(at path: [HostedPosition], _ action: @escaping () -> Void) {
        disappearances[path] = action
    }

    func updateVisibility(_ attached: Bool) {
        let next = attached ? Set(appearances.map { $0.0 }) : []
        let appearing = attached ? appearances.filter { !visibleAppearances.contains($0.0) } : []
        visibleAppearances = next

        let nextDisappear = attached ? disappearances : [:]
        let disappearing = visibleDisappearances.filter { nextDisappear[$0.key] == nil }.map(\.value)
        visibleDisappearances = nextDisappear

        for (_, action) in appearing { action() }
        for action in disappearing { action() }
    }

    func beginUpdate() {
        appearances.removeAll(keepingCapacity: true)
        disappearances.removeAll(keepingCapacity: true)
        sheets.removeAll(keepingCapacity: true)
        notifications.removeAll(keepingCapacity: true)
    }

    func retain<Value>(_ slot: Value, at key: Key) -> Value {
        let retained = previous[key] as? Value ?? slot
        current[key] = retained
        return retained
    }

    func finishUpdate() {
        previous = current
        current.removeAll(keepingCapacity: true)
    }
}

indirect enum HostedPosition: Hashable {
    case ordinal(Int)
    case key(AnyHashable)
    case branch(Bool)
    case nested(HostedPosition, HostedPosition)
}

struct HostedParagraphStyle {
    var lineLimit = 0
    var lineSpacing: CGFloat = 0
}

struct HostedIdentity {
    let state: HostingStateContext?
    var coordinateSpaces: [AnyHashable: HostedCoordinateSpace] = [:]
    var path: [HostedPosition] = []
    var environment = EnvironmentValues()
    var scrollCoordinator: HostedScrollCoordinator?
    var foreground: HierarchicalShapeStyle?
    var foregroundColor: NSColor?
    var scrollIndicatorVisibility = ScrollIndicatorVisibility.automatic
    var font: Font?
    var paragraph: HostedParagraphStyle?
    var textSelectable = false
    var textUnderlined = false
    var textTruncation: Text.TruncationMode?
    var animationTransaction: HostedAnimationTransaction?
    var submit: (() -> Void)?
    var buttonStyle: (@MainActor (ButtonStyleConfiguration) -> AnyView)?
    var labelsHidden = false

    func bindProperties<T>(of value: T) {
        let view = ObjectIdentifier(T.self)
        for (index, field) in Mirror(reflecting: value).children.enumerated() {
            (field.value as? any HostedEnvironmentProperty)?.bind(to: environment)
            if let state, let property = field.value as? any HostedStateProperty {
                let key = HostingStateContext.Key(path: path, view: view, field: index)
                property.bind(to: state, key: key)
            }
        }
    }

    func child(_ position: HostedPosition = .ordinal(0)) -> Self {
        var copy = self
        copy.path.append(position)
        return copy
    }
}

struct HostedChild {
    let position: HostedPosition
    let description: HostedPresentation?

    func flattened(includingLists: Bool) -> [HostedChild] {
        guard let description else { return [] }
        let children: [HostedChild]
        switch description.content {
        case .group(let members): children = members
        case .list(let members) where includingLists: children = members
        default: return [self]
        }
        let parent = description.structuralPath.reduce(position) { .nested($0, $1) }
        return children.flatMap { child in
            HostedChild(position: .nested(parent, child.position), description: child.description)
                .flattened(includingLists: includingLists)
        }
    }
}

@propertyWrapper
public struct State<Value> {
    private final class Slot: Observable {
        private let observation = ObservationRegistrar()
        private var storedValue: Value
        weak var context: HostingStateContext?

        init(_ value: Value) { storedValue = value }

        var value: Value {
            get {
                observation.access(self, keyPath: \.value)
                return storedValue
            }
            set {
                // Observation reports the first change in a render pass. An
                // animated @State write can follow an unanimated hover write.
                if let transaction = HostedAnimationTransaction.current { context?.recordAnimationTransaction(transaction) }
                observation.withMutation(of: self, keyPath: \.value) { storedValue = newValue }
            }
        }
    }

    private final class Storage {
        var slot: Slot
        init(_ value: Value) { slot = Slot(value) }
    }

    private let storage: Storage

    public init(wrappedValue: Value) { storage = Storage(wrappedValue) }
    public init(initialValue: Value) { self.init(wrappedValue: initialValue) }

    public var wrappedValue: Value {
        get { storage.slot.value }
        nonmutating set { storage.slot.value = newValue }
    }

    public var projectedValue: Binding<Value> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0 })
    }
}

extension State: HostedStateProperty {
    func bind(to context: HostingStateContext, key: HostingStateContext.Key) {
        storage.slot = context.retain(storage.slot, at: key)
        storage.slot.context = context
    }
}

struct HostedPresentation {
    indirect enum Content {
        case list([HostedChild])
        case group([HostedChild])
        case stack(HostedStack, [HostedChild])
        case spacer(CGFloat)
        case progress(ProgressView)
        case image(Image)
        case text(Text)
        case textField(TextField, value: String)
        case native(HostedNativeDescription)
        case popover(HostedPresentation?, HostedPopoverRequest)
        case picker(HostedPicker)
        case menu(HostedMenu)
        case section(String, HostedPresentation?)
        case divider
        case scroll(HostedPresentation?, HostedScrollCoordinator?, ScrollIndicatorVisibility, Axis.Set)
        case overlay(HostedPresentation?, HostedPresentation?, Alignment)
        case mask(HostedPresentation, HostedPresentation?, Alignment)
        case effect(HostedPresentation, HostedViewEffect)
        case background(HostedPresentation?, HostedPresentation?)
        case shape(HostedShape)
        case shadow(NSColor, radius: CGFloat, offset: CGSize)
        case button(HostedButtonLabel, checked: Bool?, action: () -> Void)
    }
    var content: Content
    var width: CGFloat?
    var height: CGFloat?
    var label: String?
    var accessibilityValue: String?
    var accessibilityChildren: AccessibilityChildBehavior?
    var accessibilityTraits: AccessibilityTraits = []
    var accessibilityAction: (@MainActor () -> Void)?
    var hostedTap: (@MainActor (Int) -> Void)?
    var hostedDrag: HostedDragAction?
    var transition: AnyTransition?
    var animationTransaction: HostedAnimationTransaction?
    var accessibilityHidden = false
    var disabled = false
    var padding = Padding()
    var shortcut: KeyboardShortcut?
    var focus: HostedFocus?
    var submit: (() -> Void)?
    var hover: ((Bool) -> Void)?
    var allowsHitTesting = true
    var hitShape: (@MainActor (CGRect) -> Path)?
    var geometryChanged: (@MainActor (NSView) -> Void)?
    var coordinateSpaces: [HostedCoordinateSpace] = []
    var isGeometryReader = false
    var tag: AnyHashable?
    var id: AnyHashable?
    var structuralPath: [HostedPosition] = []
    var alignment = Alignment.center
    var controlSize: NSControl.ControlSize?
    var contextMenuRows: [HostedMenuRow] = []
    var borderless = false
    var clipPath: (@MainActor (CGRect) -> Path)?
    var help: String?
    var hidesButtonTitle = false
    var offset = CGPoint.zero
    var scale: CGFloat = 1
    var opacity: CGFloat = 1
    var minWidth: CGFloat?
    var maxWidth: CGFloat?
    var minHeight: CGFloat?
    var maxHeight: CGFloat?

    /// View-producing modifiers attach to each Group member in the surrounding container.
    func mapGroupMembers(_ apply: (HostedPresentation, HostedPosition?) -> HostedPresentation) -> HostedPresentation {
        guard case .group(let children) = content else { return apply(self, nil) }
        var copy = self
        copy.content = .group(children.map { child in
            HostedChild(position: child.position, description: child.description.map { apply($0, child.position) })
        })
        return copy
    }

    func scoped(to position: HostedPosition) -> Self {
        var copy = self
        copy.structuralPath.insert(position, at: 0)
        return copy
    }

    struct Padding {
        var top: CGFloat = 0
        var left: CGFloat = 0
        var bottom: CGFloat = 0
        var right: CGFloat = 0
    }
}

indirect enum HostedButtonLabel {
    case image(Image)
    case text(Text)
    case content(HostedPresentation)

    init(_ presentation: HostedPresentation) {
        switch presentation.content {
        case .text(let text): self = .text(text)
        case .image(let image): self = .image(image)
        default: self = .content(presentation)
        }
    }
}

enum HostedStack {
    case horizontal(VerticalAlignment, CGFloat)
    case vertical(HorizontalAlignment, CGFloat)
    case overlaid(Alignment)
    case grid(HostedGrid)
    case fits(Axis.Set)

    var horizontal: Bool {
        if case .horizontal = self { return true }
        return false
    }

    var spacing: CGFloat {
        switch self {
        case .horizontal(_, let spacing), .vertical(_, let spacing): return spacing
        case .overlaid, .fits: return 0
        case .grid(let grid): return grid.spacing
        }
    }
}

private protocol HostedView {
    func presentation(at identity: HostedIdentity) -> HostedPresentation?
}

extension ViewModifierContent: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? { resolve(identity) }
}

extension EmptyView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? { nil }
}

extension Optional: HostedView where Wrapped: View {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        self?.hostedPresentation(at: identity.child())
    }
}

extension ViewList: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        var children: [HostedChild] = []
        func append(_ view: some View) {
            let position = HostedPosition.ordinal(children.count)
            children.append(HostedChild(position: position, description: view.hostedPresentation(at: identity.child(position))))
        }
        repeat append(each content)
        return HostedPresentation(content: .list(children))
    }
}

extension Group: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        let position = HostedPosition.ordinal(0)
        let description = content.hostedPresentation(at: identity.child(position))
        let child = HostedChild(position: position, description: description)
        return HostedPresentation(content: .group(child.flattened(includingLists: true)),
                                  structuralPath: description?.structuralPath ?? [])
    }
}

private func stackChildren(_ content: some View, at identity: HostedIdentity, includingLists: Bool = false) -> [HostedChild] {
    guard let description = content.hostedPresentation(at: identity.child()) else { return [] }
    if case .list(let children) = description.content, description.structuralPath.isEmpty {
        return children.flatMap { $0.flattened(includingLists: includingLists) }
    }
    return HostedChild(position: .ordinal(0), description: description).flattened(includingLists: includingLists)
}

extension HStack: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .stack(.horizontal(alignment, spacing), stackChildren(content, at: identity)))
    }
}

extension ProgressView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .progress(self))
    }
}

extension VStack: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .stack(.vertical(alignment, spacing), stackChildren(content, at: identity)))
    }
}

extension ViewThatFits: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .stack(.fits(axes), stackChildren(content, at: identity, includingLists: true)))
    }
}

extension LazyVStack: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .stack(.vertical(alignment, spacing), stackChildren(content, at: identity, includingLists: true)))
    }
}

extension LazyVGrid: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        let grid = HostedGrid(columns: columns, alignment: alignment, spacing: spacing)
        return HostedPresentation(content: .stack(.grid(grid), stackChildren(content, at: identity, includingLists: true)))
    }
}

extension ShadowView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        let base = content.hostedPresentation(at: identity.child())
        // The unscrolled shadow is outside the base layout, as for a native window shadow.
        let backing = HostedPresentation(content: .shadow(color.native, radius: radius, offset: offset))
        guard let base else { return HostedPresentation(content: .background(nil, backing)) }
        return base.mapGroupMembers { child, _ in
            var result = HostedPresentation(content: .background(child, backing))
            result.structuralPath = child.structuralPath
            return result
        }
    }
}

extension AnyView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? { render(identity.child()) }
}

extension ZStack: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        let children = stackChildren(content, at: identity, includingLists: true)
        return HostedPresentation(content: .stack(.overlaid(alignment), children))
    }
}

extension Color: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .shape(HostedShape(path: { Rectangle().path(in: $0) }, color: native)))
    }
}

extension LinearGradient: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        Rectangle().fill(self).hostedPresentation(at: identity.child())
    }
}

extension LinearGradientFill: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .shape(HostedShape(path: { shape.path(in: $0) },
                                                        gradient: .linear(HostedLinearGradient(gradient)))))
    }
}

extension RadialGradient: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        Rectangle().fill(self).hostedPresentation(at: identity.child())
    }
}

extension RadialGradientFill: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .shape(HostedShape(path: { shape.path(in: $0) },
                                                        gradient: .radial(HostedRadialGradient(gradient)))))
    }
}

extension AngularGradient: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        Rectangle().fill(self).hostedPresentation(at: identity.child())
    }
}

extension AngularGradientPaint: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .shape(HostedShape(
            path: { shape.path(in: $0.insetBy(dx: inset, dy: inset)) },
            gradient: .angular(HostedAngularGradient(gradient)), strokeStyle: stroke)))
    }
}

extension ShapePaint: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        let color = fill?.native ?? identity.foregroundColor ??
            (identity.foreground == .secondary ? .secondaryLabelColor : .labelColor)
        return HostedPresentation(content: .shape(HostedShape(path: { shape.path(in: $0.insetBy(dx: inset, dy: inset)) }, color: color, strokeStyle: strokeStyle)))
    }
}

extension BackgroundView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        let base = content.hostedPresentation(at: identity.child(.ordinal(0)))
        let accessory = identity.child(.ordinal(1))
        guard let base else {
            return HostedPresentation(content: .background(nil, background.hostedPresentation(at: accessory)))
        }
        return base.mapGroupMembers { child, position in
            let scoped = position.map { accessory.child($0) } ?? accessory
            let backing = background.hostedPresentation(at: scoped)
            var result = HostedPresentation(content: .background(child, backing))
            result.structuralPath = child.structuralPath
            return result
        }
    }
}

extension ClippedShapeView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        guard let base = content.hostedPresentation(at: identity.child()) else { return nil }
        return base.mapGroupMembers { child, _ in
            var result = HostedPresentation(content: .overlay(child, nil, .center))
            result.structuralPath = child.structuralPath
            result.clipPath = { bounds.path(in: $0) }
            return result
        }
    }
}

extension PositionedView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        guard let base = content.hostedPresentation(at: identity.child()) else { return nil }
        return base.mapGroupMembers { child, _ in
            HostedPresentation(content: .effect(child, .position(point)), structuralPath: child.structuralPath)
        }
    }
}

extension RotatedView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        guard let base = content.hostedPresentation(at: identity.child()) else { return nil }
        return base.mapGroupMembers { child, _ in
            HostedPresentation(content: .effect(child, .rotation(angle, anchor: anchor)), structuralPath: child.structuralPath)
        }
    }
}

extension RectangularClipView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        guard let base = content.hostedPresentation(at: identity.child()) else { return nil }
        return base.mapGroupMembers { child, _ in
            HostedPresentation(content: .effect(child, .clip(antialiased: antialiased)), structuralPath: child.structuralPath)
        }
    }
}

extension BlurredView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        guard let base = content.hostedPresentation(at: identity.child()) else { return nil }
        guard radius.isFinite, radius > 0 else { return base }
        return base.mapGroupMembers { child, _ in
            HostedPresentation(content: .effect(child, .blur(radius: radius, opaque: opaque)), structuralPath: child.structuralPath)
        }
    }
}

extension DragGestureView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        guard let base = content.hostedPresentation(at: identity.child()) else { return nil }
        let action = recognizer.native(spaces: identity.coordinateSpaces)
        return base.mapGroupMembers { child, _ in
            var child = child
            if child.hostedDrag == nil { child.hostedDrag = action }
            return child
        }
    }
}

extension Spacer: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? { HostedPresentation(content: .spacer(minLength)) }
}

extension OptionalView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? { content?.hostedPresentation(at: identity.child()) }
}

extension ConditionalView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        func render(_ view: some View, first: Bool) -> HostedPresentation? {
            let branch = HostedPosition.branch(first)
            return view.hostedPresentation(at: identity.child(branch))?.scoped(to: branch)
        }
        switch content {
        case .first(let view): return render(view, first: true)
        case .second(let view): return render(view, first: false)
        }
    }
}

extension Image: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        guard image != nil else { return nil }
        var copy = self
        copy.foreground = foreground ?? identity.foreground
        copy.imageForegroundColor = foreground == nil ? identity.foregroundColor : nil
        return HostedPresentation(content: .image(copy))
    }
}

extension Text: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        var copy = self
        copy.foreground = foreground ?? identity.foreground
        copy.textForegroundColor = textForegroundColor ?? (foreground == nil ? identity.foregroundColor : nil)
        copy.nativeFont = nativeFont ?? identity.font?.native
        copy.paragraph = identity.paragraph
        copy.selectable = identity.textSelectable
        copy.underlined = underlined || identity.textUnderlined
        copy.truncation = identity.textTruncation
        return HostedPresentation(content: .text(copy))
    }
}

extension OnReceiveView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        identity.state?.receive(publisher, at: identity.path, action: action)
        return content.hostedPresentation(at: identity.child())
    }
}

extension SheetView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        if isPresented.wrappedValue, let state = identity.state {
            let inherited = identity.environment
            let request = HostedSheetRequest(
                id: identity.path,
                isPresented: isPresented,
                onDismiss: onDismiss,
                makeController: {
                    NSHostingController(rootView: InheritedSheetEnvironment(content: presentation(), inherited: inherited))
                },
                updateController: { controller in
                    let controller = controller as? NSHostingController<InheritedSheetEnvironment<Presentation>>
                    controller?.rootView = InheritedSheetEnvironment(content: presentation(), inherited: inherited)
                })
            state.present(request)
        }
        return content.hostedPresentation(at: identity.child())
    }
}

extension AnimatedValueView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        let key = HostingStateContext.Key(path: identity.path, view: ObjectIdentifier(Self.self), field: 0)
        let input = identity.state?.retain(AnimationInput<Value>(), at: key)
        var child = identity.child()
        if input?.changed(value) == true { child.animationTransaction = HostedAnimationTransaction(animation: animation) }
        return content.hostedPresentation(at: child)
    }
}

extension GeometryObservationView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        let key = HostingStateContext.Key(path: identity.path, view: ObjectIdentifier(Self.self), field: 0)
        let reading = MainActor.assumeIsolated { identity.state?.retain(GeometryReading<Value>(), at: key) ?? GeometryReading<Value>() }
        var result = content.hostedPresentation(at: identity.child())
        let previous = result?.geometryChanged
        let spaces = identity.coordinateSpaces
        result?.geometryChanged = { view in
            previous?(view)
            reading.deliver(transform(GeometryProxy(view, spaces: spaces)), to: action)
        }
        return result
    }
}

extension CoordinateSpaceView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        var child = identity.child()
        guard case .named(let name) = space else { return content.hostedPresentation(at: child) }
        let space = HostedCoordinateSpace()
        child.coordinateSpaces[name] = space
        var result = content.hostedPresentation(at: child)
        result?.coordinateSpaces.append(space)
        return result
    }
}

extension GeometryReader: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        identity.bindProperties(of: self)
        let children = geometry.map { stackChildren(content($0), at: identity) } ?? []
        var result = HostedPresentation(content: .stack(.overlaid(.topLeading), children))
        result.isGeometryReader = true
        let spaces = identity.coordinateSpaces
        result.geometryChanged = { view in
            let next = GeometryProxy(view, spaces: spaces)
            if geometry != next { geometry = next }
        }
        return result
    }
}

extension PopoverView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        let base = content.hostedPresentation(at: identity.child())
        // Read the binding even before presentation to register a dependency on state.
        _ = isPresented.wrappedValue
        let binding = isPresented
        var environment = identity.environment
        environment.dismiss = DismissAction { binding.wrappedValue = false }
        let edge: NSRectEdge
        switch arrowEdge {
        case .top: edge = .maxY
        case .leading: edge = .minX
        case .trailing: edge = .maxX
        case .bottom, nil: edge = .minY
        }
        let request = HostedPopoverRequest(isPresented: binding, edge: edge, makeController: {
            NSHostingController(rootView: InheritedPopoverEnvironment(content: presentation(), environment: environment))
        }, updateController: { controller in
            let controller = controller as? NSHostingController<InheritedPopoverEnvironment<Presentation>>
            controller?.rootView = InheritedPopoverEnvironment(content: presentation(), environment: environment)
        })
        return HostedPresentation(content: .popover(base, request))
    }
}

extension InheritedPopoverEnvironment: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        var child = identity.child()
        child.environment = environment
        return content.hostedPresentation(at: child)
    }
}

extension InheritedSheetEnvironment: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        var child = identity.child()
        let dismiss = child.environment.dismiss
        child.environment = inherited
        child.environment.dismiss = dismiss
        return content.hostedPresentation(at: child)
    }
}

extension OverlayView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        let base = content.hostedPresentation(at: identity.child(.ordinal(0)))
        let accessory = identity.child(.ordinal(1))
        guard let base else {
            let painted = overlay.hostedPresentation(at: accessory)
            return painted.map { HostedPresentation(content: .overlay(nil, $0, alignment)) }
        }
        return base.mapGroupMembers { child, position in
            let scoped = position.map { accessory.child($0) } ?? accessory
            let painted = overlay.hostedPresentation(at: scoped)
            var result = HostedPresentation(content: .overlay(child, painted, alignment))
            result.structuralPath = child.structuralPath
            return result
        }
    }
}

extension MaskedView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        guard let base = content.hostedPresentation(at: identity.child(.ordinal(0))) else { return nil }
        let accessory = identity.child(.ordinal(1))
        return base.mapGroupMembers { child, position in
            let scoped = position.map { accessory.child($0) } ?? accessory
            let mask = mask.hostedPresentation(at: scoped)
            return HostedPresentation(content: .mask(child, mask, alignment), structuralPath: child.structuralPath)
        }
    }
}

extension ScrollView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .scroll(content.hostedPresentation(at: identity.child()), identity.scrollCoordinator,
                                            showsIndicators ? identity.scrollIndicatorVisibility : .hidden, axes))
    }
}

extension ScrollViewReader: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        let key = HostingStateContext.Key(path: identity.path, view: ObjectIdentifier(Self.self), field: 0)
        let coordinator = identity.state?.retain(HostedScrollCoordinator(), at: key) ?? HostedScrollCoordinator()
        var child = identity.child()
        child.scrollCoordinator = coordinator
        return content(ScrollViewProxy(coordinator: coordinator)).hostedPresentation(at: child)
    }
}

extension OnChangeView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        registerChange(at: identity)
        return content.hostedPresentation(at: identity.child())
    }
}

extension Divider: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .divider)
    }
}

extension Section: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .section(title, content.hostedPresentation(at: identity.child())))
    }
}

extension Picker: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        let picker = hostedPicker(at: identity)
        if picker.style == .segmented { return picker.segmentedPresentation(at: identity) }
        return HostedPresentation(content: .picker(picker))
    }
}

extension Menu: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        guard var anchor = label.hostedPresentation(at: identity.child(.ordinal(0))) else { return nil }
        let rows = content.hostedPresentation(at: identity.child(.ordinal(1))).map { HostedMenuRow.rows(in: $0) } ?? []
        let menu = HostedMenu(label: anchor, rows: rows)
        if case .content = HostedButtonLabel(anchor) {
            return HostedPresentation(content: .menu(menu), label: anchor.menuLabel.title, hitShape: anchor.hitShape)
        }
        anchor.content = .menu(menu)
        return anchor
    }
}

extension ContextMenuView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        guard let base = content.hostedPresentation(at: identity.child(.ordinal(0))) else { return nil }
        guard let menu = items.hostedPresentation(at: identity.child(.ordinal(1))) else { return base }
        let rows = HostedMenuRow.rows(in: menu)
        return base.mapGroupMembers { member, _ in
            var member = member
            member.contextMenuRows = rows
            return member
        }
    }
}

extension TextField: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        var copy = self
        copy.nativeFont = identity.font?.native
        copy.foregroundColor = identity.foregroundColor ??
            (identity.foreground == .secondary ? .secondaryLabelColor : nil)
        return HostedPresentation(content: .textField(copy, value: text.wrappedValue), submit: identity.submit)
    }
}

extension Button: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        let basePresentation: HostedPresentation?
        if let customStyle = identity.buttonStyle {
            var inner = identity.child()
            inner.buttonStyle = nil
            let styled = customStyle(ButtonStyleConfiguration(role: role, label: .init(content: AnyView(label)), isPressed: false))
            basePresentation = styled.hostedPresentation(at: inner)
        } else {
            basePresentation = label.hostedPresentation(at: identity.child())
        }
        guard var presentation = basePresentation else { return nil }
        let rendered = HostedButtonLabel(presentation)
        if case .content = rendered {
            return HostedPresentation(content: .button(.content(presentation), checked: nil, action: action),
                                      hitShape: presentation.hitShape)
        }
        presentation.content = .button(rendered, checked: nil, action: action)
        return presentation
    }
}

extension Toggle: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        guard let label = label as? Text else { return nil }
        return HostedPresentation(content: .button(.text(label), checked: isOn.wrappedValue,
                                                   action: { isOn.wrappedValue.toggle() }),
                                  hidesButtonTitle: labelHidden)
    }
}

extension ForEach: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        var seen: Set<HostedPosition> = []
        let children = data.compactMap { element -> HostedChild? in
            let key = HostedPosition.key(AnyHashable(element[keyPath: id]))
            guard seen.insert(key).inserted else { return nil }
            return HostedChild(position: key, description: content(element).hostedPresentation(at: identity.child(key)))
        }
        return HostedPresentation(content: .list(children))
    }
}

extension ModifiedView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        switch storage {
        case let .modified(content, modifier):
            return presentation(of: content, modifier: modifier, at: identity)
        }
    }

    private func presentation(of content: Content, modifier: Modifier, at identity: HostedIdentity) -> HostedPresentation? {
        var child = identity.child()
        switch modifier {
        case .disabled(let disabled):
            child.environment.isEnabled = child.environment.isEnabled && !disabled
        case .environment(let type, let object):
            child.environment.objects[type] = object
        case .environmentValue(let apply):
            apply(&child.environment)
        case .scrollIndicators(let visibility):
            child.scrollIndicatorVisibility = visibility
        case .font(let font):
            child.font = font
        case .onSubmit(let action):
            let outer = child.submit
            child.submit = { action(); outer?() }
        case .textSelection(let enabled):
            child.textSelectable = enabled
        case .truncation(let mode):
            child.textTruncation = mode
        case .underline(let enabled):
            child.textUnderlined = enabled
        case .lineLimit(let limit):
            var style = child.paragraph ?? HostedParagraphStyle()
            style.lineLimit = max(0, limit ?? 0)
            child.paragraph = style
        case .lineSpacing(let spacing):
            var style = child.paragraph ?? HostedParagraphStyle()
            style.lineSpacing = spacing.isFinite ? max(0, spacing) : 0
            child.paragraph = style
        case .id(let id):
            child = identity.child(.key(id))
        case .foreground(let foreground):
            child.foreground = foreground
            child.foregroundColor = nil
        case .foregroundColor(let color):
            child.foregroundColor = color.native
            child.foreground = nil
        case .buttonStyle(_, let custom):
            child.buttonStyle = custom
        case .labelsHidden:
            child.labelsHidden = true
        case .transaction(let transform):
            var tx = Transaction(animation: child.animationTransaction?.animation)
            transform(&tx)
            if tx.disablesAnimations { child.animationTransaction = HostedAnimationTransaction(animation: nil) }
        default:
            break
        }
        guard let presentation = content.hostedPresentation(at: child) else { return nil }
        if case .onAppear(let action) = modifier {
            identity.state?.onAppear(at: identity.path + presentation.structuralPath, action)
        }
        if case .onDisappear(let action) = modifier {
            identity.state?.onDisappear(at: identity.path + presentation.structuralPath, action)
        }
        return presentation.mapGroupMembers { member, _ in
            var presentation = member
            switch modifier {
            case .frame(let width, let height, let alignment):
                presentation.width = width ?? presentation.width
                presentation.height = height ?? presentation.height
                presentation.alignment = alignment
            case .accessibilityLabel(let label):
                presentation.label = label
            case .accessibilityValue(let value):
                presentation.accessibilityValue = value
            case .accessibilityChildren(let children):
                presentation.accessibilityChildren = children
            case .accessibilityTraits(let traits):
                presentation.accessibilityTraits.formUnion(traits)
            case .accessibilityAction(let action):
                presentation.accessibilityAction = action
            case .tap(let count, let action):
                presentation.hostedTap = { if $0 == count { action() } }
            case .transition(let transition):
                presentation.transition = transition
            case .accessibilityHidden(let hidden):
                presentation.accessibilityHidden = hidden
            case .disabled(let disabled):
                presentation.disabled = presentation.disabled || disabled
            case .padding(let edges, let length):
                if edges.contains(.top) { presentation.padding.top += length; presentation.height? += length }
                if edges.contains(.leading) { presentation.padding.left += length; presentation.width? += length }
                if edges.contains(.bottom) { presentation.padding.bottom += length; presentation.height? += length }
                if edges.contains(.trailing) { presentation.padding.right += length; presentation.width? += length }
            case .paddingInsets(let insets):
                presentation.padding.top += insets.top; presentation.height? += insets.top
                presentation.padding.left += insets.leading; presentation.width? += insets.leading
                presentation.padding.bottom += insets.bottom; presentation.height? += insets.bottom
                presentation.padding.right += insets.trailing; presentation.width? += insets.trailing
            case .fixedSize(let horizontal, let vertical):
                if case .text(var text) = presentation.content {
                    text.wraps = !horizontal && vertical
                    presentation.content = .text(text)
                }
            case .keyboardShortcut(let shortcut):
                presentation.shortcut = shortcut
            case .onAppear, .onDisappear, .transaction, .environment, .environmentValue, .scrollIndicators, .labelsHidden, .noop:
                break
            case .onHover(let action):
                presentation.hover = action
            case .allowsHitTesting(let enabled):
                presentation.allowsHitTesting = presentation.allowsHitTesting && enabled
            case .contentShape(let path):
                presentation.hitShape = path
            case .onSubmit:
                break
            case .help(let help):
                presentation.help = help
            case .focused(let focus):
                _ = focus.isFocused() // Track the binding even when body only projects it.
                presentation.focus = focus
            case .tag(let tag):
                presentation.tag = tag
            case .foreground, .foregroundColor, .font, .lineLimit, .lineSpacing, .textSelection, .truncation, .underline:
                break
            case .opacity(let opacity):
                presentation.opacity *= min(1, max(0, opacity))
            case .offset(let offset):
                presentation.offset.x += offset.x
                presentation.offset.y += offset.y
            case .scale(let scale):
                presentation.scale *= scale
            case .controlSize(let size):
                presentation.controlSize = size
            case .buttonStyle(let borderless, _):
                if borderless { presentation.borderless = true }
            case .menuStyle(let style):
                if style == .borderlessButton { presentation.borderless = true }
            case .menuIndicator(let visibility):
                if case .menu(var menu) = presentation.content {
                    menu.indicator = visibility
                    presentation.content = .menu(menu)
                }
            case .id(let id):
                presentation.id = id
            case .flexibleFrame(let minWidth, let maxWidth, let minHeight, let maxHeight, let alignment):
                presentation.minWidth = minWidth ?? presentation.minWidth
                presentation.maxWidth = maxWidth ?? presentation.maxWidth
                presentation.minHeight = minHeight ?? presentation.minHeight
                presentation.maxHeight = maxHeight ?? presentation.maxHeight
                presentation.alignment = alignment
            }
            return presentation
        }
    }
}

extension View {
    func hostedPresentation(at identity: HostedIdentity = HostedIdentity(state: nil)) -> HostedPresentation? {
        var result: HostedPresentation?
        if let leaf = self as? any HostedView { result = leaf.presentation(at: identity) }
        else {
            identity.bindProperties(of: self)
            if let native = self as? any NSViewRepresentable { result = native.hostedNativeView(at: identity) }
            else if Body.self != Never.self { result = body.hostedPresentation(at: identity.child()) }
        }
        if result?.animationTransaction == nil { result?.animationTransaction = identity.animationTransaction }
        return result
    }
}

public enum WindowsSwiftUI {
    /// Paints at a device-pixel origin. The scale converts the view's frame from
    /// logical points into device pixels and defaults to one.
    @discardableResult
    public static func draw<Content: View>(_ view: Content, in dc: UnsafeMutableRawPointer, x: Int32, y: Int32,
                                          scale: Double = 1) -> Bool {
        guard scale.isFinite, scale > 0, let presentation = view.hostedPresentation(),
              case .image(let image) = presentation.content else { return false }
        func pixels(_ value: CGFloat?) -> Int32? {
            guard let value else { return -1 }
            let result = (Double(value) * scale).rounded()
            guard result.isFinite, result >= 0, result <= Double(Int32.max) else { return nil }
            return Int32(result)
        }
        guard let url = image.image?.sourceURL,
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
        view.hostedPresentation()?.label
    }
}
