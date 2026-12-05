@_exported import AppKit
@_exported import Foundation
import CraDrawing
import Observation

@preconcurrency @MainActor
public protocol View {
    associatedtype Body: View
    @ViewBuilder var body: Body { get }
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

public struct EmptyView: View {
    public init() {}
    public var body: Never { fatalError("EmptyView is rendered by the host") }
}

public struct ViewList<each Content: View>: View {
    let content: (repeat each Content)
    public var body: Never { fatalError("ViewList is rendered by the host") }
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

    public var body: Never { fatalError("OverlayView is rendered by its host") }
}

public extension View {
    func background<Background: View>(_ background: Background) -> BackgroundView<Self, Background> {
        BackgroundView(content: self, background: background)
    }

    func background<Background: View>(@ViewBuilder content: () -> Background) -> BackgroundView<Self, Background> {
        background(content())
    }

    func clipShape<Bounds: Shape>(_ bounds: Bounds) -> ClippedShapeView<Self, Bounds> {
        ClippedShapeView(content: self, bounds: bounds)
    }

    func overlay<Overlay: View>(@ViewBuilder content: () -> Overlay) -> OverlayView<Self, Overlay> {
        OverlayView(content: self, overlay: content())
    }
}

public struct Image: View {
    public enum Interpolation: Int32 {
        case none, low, medium, high
    }

    var image: NSImage?
    var foreground: HierarchicalShapeStyle?
    var foregroundColor: NSColor?
    var stretches = false
    var sampling = Interpolation.medium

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
        case frame(width: CGFloat?, height: CGFloat?, alignment: Alignment)
        case accessibilityLabel(String)
        case disabled(Bool)
        case padding(Edge.Set, CGFloat)
        case fixedSize(horizontal: Bool, vertical: Bool)
        case keyboardShortcut(KeyboardShortcut)
        case onAppear(() -> Void)
        case environment(ObjectIdentifier, AnyObject)
        case focused(HostedFocus)
        case tag(AnyHashable)
        case foreground(HierarchicalShapeStyle)
        case foregroundColor(Color)
        case controlSize(NSControl.ControlSize)
        case plainButton
        case id(AnyHashable)
        case flexibleFrame(minWidth: CGFloat?, maxWidth: CGFloat?, minHeight: CGFloat?, maxHeight: CGFloat?, alignment: Alignment)
    }

    let content: Content
    let modifier: Modifier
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

    func accessibilityLabel(_ label: String) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .accessibilityLabel(label))
    }

    func padding(_ length: CGFloat) -> ModifiedView<Self> { padding(.all, length) }

    func fixedSize(horizontal: Bool, vertical: Bool) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .fixedSize(horizontal: horizontal, vertical: vertical))
    }

    func keyboardShortcut(_ shortcut: KeyboardShortcut) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .keyboardShortcut(shortcut))
    }

    func foregroundStyle(_ style: HierarchicalShapeStyle) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .foreground(style))
    }

    func foregroundStyle(_ color: Color) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .foregroundColor(color))
    }

    func controlSize(_ size: NSControl.ControlSize) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .controlSize(size))
    }

    func buttonStyle(_ style: PlainButtonStyle) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .plainButton)
    }

    func tag<Value: Hashable>(_ value: Value) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .tag(AnyHashable(value)))
    }

    func onAppear(perform action: @escaping () -> Void) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .onAppear(action))
    }

    func padding(_ edges: Edge.Set, _ length: CGFloat) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .padding(edges, length))
    }

    func disabled(_ disabled: Bool) -> ModifiedView<Self> {
        ModifiedView(content: self, modifier: .disabled(disabled))
    }
}

public enum Edge {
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

public enum Alignment { case center, leading, top, topLeading, bottom }
public enum HorizontalAlignment { case leading, center, trailing }
public enum VerticalAlignment { case top, center, bottom, firstTextBaseline }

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

public enum HierarchicalShapeStyle { case primary, secondary }

public struct Font {
    let pointSize: CGFloat
    var weight: NSFont.Weight = .regular

    public static let headline = Font(pointSize: 13, weight: .semibold)
    public static func system(size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        Font(pointSize: size, weight: weight)
    }
}

public struct Text: View {
    let string: String
    var nativeFont: NSFont?
    var foreground: HierarchicalShapeStyle?
    var foregroundColor: NSColor?
    var wraps = false
    var alignment = NSTextAlignment.left

    public init(_ string: String) { self.string = string }

    public var body: Never { fatalError("Text is rendered by its host") }

    public func foregroundStyle(_ style: HierarchicalShapeStyle) -> Text {
        var result = self
        result.foreground = style
        return result
    }

    public func multilineTextAlignment(_ alignment: TextAlignment) -> Text {
        var copy = self
        copy.wraps = true
        copy.alignment = alignment.native
        return copy
    }

    public func font(_ font: Font?) -> Text {
        var result = self
        result.nativeFont = font.map { NSFont.systemFont(ofSize: $0.pointSize, weight: $0.weight) }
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

public struct PlainButtonStyle {
    public static var plain: Self { Self() }
}

public struct TextField: View {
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

public extension TextField {
    // The Win32 EDIT control drawn by the host carries its native border.
    func textFieldStyle(_ style: RoundedBorderTextFieldStyle) -> Self { self }
}

public enum ButtonRole { case cancel, destructive }
public enum KeyboardShortcut { case defaultAction, cancelAction }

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
    let isOn: Binding<Bool>
    let label: Label

    public init(isOn: Binding<Bool>, @ViewBuilder label: () -> Label) {
        self.isOn = isOn
        self.label = label()
    }

    public var body: Never { fatalError("Toggle is rendered by the host") }
}

public struct CheckboxToggleStyle {
    public static var checkbox: Self { Self() }
}

public extension Toggle {
    // The Windows host uses the standard checkbox for boolean rows.
    func toggleStyle(_ style: CheckboxToggleStyle) -> Self { self }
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
    let label: Label
    let action: () -> Void

    public init(role: ButtonRole? = nil, action: @escaping () -> Void, @ViewBuilder label: () -> Label) {
        self.label = label()
        self.action = action
    }

    public var body: Never { fatalError("Button is rendered by its host") }
}

public extension Button where Label == Text {
    init(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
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
    private var changes: [() -> Void] = []
    private(set) var sheets: [HostedSheetRequest] = []

    func present(_ sheet: HostedSheetRequest) { sheets.append(sheet) }

    func afterUpdate(_ action: @escaping () -> Void) { changes.append(action) }

    func reportChanges() {
        let actions = changes
        changes.removeAll(keepingCapacity: true)
        actions.forEach { $0() }
    }

    func onAppear(at path: [HostedPosition], _ action: @escaping () -> Void) {
        appearances.append((path, action))
    }

    func updateVisibility(_ attached: Bool) {
        let next = attached ? Set(appearances.map { $0.0 }) : []
        let appearing = attached ? appearances.filter { !visibleAppearances.contains($0.0) } : []
        visibleAppearances = next
        for (_, action) in appearing { action() }
    }

    func beginUpdate() {
        appearances.removeAll(keepingCapacity: true)
        sheets.removeAll(keepingCapacity: true)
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

enum HostedPosition: Hashable {
    case ordinal(Int)
    case key(AnyHashable)
}

struct HostedIdentity {
    let state: HostingStateContext?
    var path: [HostedPosition] = []
    var environment = EnvironmentValues()
    var scrollCoordinator: HostedScrollCoordinator?
    var foreground: HierarchicalShapeStyle?
    var foregroundColor: NSColor?

    func child(_ position: HostedPosition = .ordinal(0)) -> Self {
        var copy = self
        copy.path.append(position)
        return copy
    }
}

struct HostedChild {
    let position: HostedPosition
    let description: HostedPresentation?
}

@propertyWrapper
public struct State<Value> {
    private final class Slot: Observable {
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

    private final class Storage {
        var slot: Slot
        init(_ value: Value) { slot = Slot(value) }
    }

    private let storage: Storage

    public init(wrappedValue: Value) { storage = Storage(wrappedValue) }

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
    }
}

struct HostedPresentation {
    indirect enum Content {
        case list([HostedChild])
        case stack(HostedStack, [HostedChild])
        case spacer(CGFloat)
        case image(Image)
        case text(Text)
        case textField(TextField, value: String)
        case picker(HostedPicker)
        case section(String, HostedPresentation?)
        case divider
        case scroll(HostedPresentation?, HostedScrollCoordinator?)
        case overlay(HostedPresentation?, HostedPresentation?)
        case background(HostedPresentation?, HostedPresentation?)
        case shape(HostedShape)
        case button(HostedButtonLabel, checked: Bool?, action: () -> Void)
    }
    var content: Content
    var width: CGFloat?
    var height: CGFloat?
    var label: String?
    var disabled = false
    var padding = Padding()
    var shortcut: KeyboardShortcut?
    var focus: HostedFocus?
    var tag: AnyHashable?
    var id: AnyHashable?
    var alignment = Alignment.center
    var controlSize: NSControl.ControlSize?
    var borderless = false
    var clipPath: (@MainActor (CGRect) -> Path)?
    var minWidth: CGFloat?
    var maxWidth: CGFloat?
    var minHeight: CGFloat?
    var maxHeight: CGFloat?

    struct Padding {
        var top: CGFloat = 0
        var left: CGFloat = 0
        var bottom: CGFloat = 0
        var right: CGFloat = 0
    }
}

enum HostedButtonLabel {
    case image(Image)
    case text(Text)
}

enum HostedStack {
    case horizontal(VerticalAlignment, CGFloat)
    case vertical(HorizontalAlignment, CGFloat)
    case overlaid(Alignment)

    var horizontal: Bool {
        if case .horizontal = self { return true }
        return false
    }

    var spacing: CGFloat {
        switch self {
        case .horizontal(_, let spacing), .vertical(_, let spacing): return spacing
        case .overlaid: return 0
        }
    }
}

private protocol HostedView {
    func presentation(at identity: HostedIdentity) -> HostedPresentation?
}

extension EmptyView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? { nil }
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

private func stackChildren(_ content: some View, at identity: HostedIdentity) -> [HostedChild] {
    let description = content.hostedPresentation(at: identity.child())
    if case .list(let children) = description?.content { return children }
    return [HostedChild(position: .ordinal(0), description: description)]
}

extension HStack: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .stack(.horizontal(alignment, spacing), stackChildren(content, at: identity)))
    }
}

extension VStack: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .stack(.vertical(alignment, spacing), stackChildren(content, at: identity)))
    }
}

extension ZStack: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .stack(.overlaid(alignment), stackChildren(content, at: identity)))
    }
}

extension Color: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .shape(HostedShape(path: { Rectangle().path(in: $0) }, color: native)))
    }
}

extension ShapePaint: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .shape(HostedShape(path: { shape.path(in: $0) }, color: fill.native, lineWidth: lineWidth)))
    }
}

extension BackgroundView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        let base = content.hostedPresentation(at: identity.child(.ordinal(0)))
        let backing = background.hostedPresentation(at: identity.child(.ordinal(1)))
        return HostedPresentation(content: .background(base, backing))
    }
}

extension ClippedShapeView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        guard let base = content.hostedPresentation(at: identity.child()) else { return nil }
        var result = HostedPresentation(content: .overlay(base, nil))
        result.clipPath = { bounds.path(in: $0) }
        return result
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
        switch content {
        case .first(let view): return view.hostedPresentation(at: identity.child(.ordinal(0)))
        case .second(let view): return view.hostedPresentation(at: identity.child(.ordinal(1)))
        }
    }
}

extension Image: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        guard image != nil else { return nil }
        var copy = self
        copy.foreground = foreground ?? identity.foreground
        copy.foregroundColor = foreground == nil ? identity.foregroundColor : nil
        return HostedPresentation(content: .image(copy))
    }
}

extension Text: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        var copy = self
        copy.foreground = foreground ?? identity.foreground
        copy.foregroundColor = foreground == nil ? identity.foregroundColor : nil
        return HostedPresentation(content: .text(copy))
    }
}

extension SheetView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        if isPresented.wrappedValue, let state = identity.state {
            let objects = identity.environment.objects
            let request = HostedSheetRequest(
                id: identity.path,
                isPresented: isPresented,
                onDismiss: onDismiss,
                makeController: {
                    NSHostingController(rootView: InheritedSheetEnvironment(content: presentation(), objects: objects))
                },
                updateController: { controller in
                    let controller = controller as? NSHostingController<InheritedSheetEnvironment<Presentation>>
                    controller?.rootView = InheritedSheetEnvironment(content: presentation(), objects: objects)
                })
            state.present(request)
        }
        return content.hostedPresentation(at: identity.child())
    }
}

extension InheritedSheetEnvironment: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        var child = identity.child()
        child.environment.objects = objects
        return content.hostedPresentation(at: child)
    }
}

extension OverlayView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        let base = content.hostedPresentation(at: identity.child(.ordinal(0)))
        let painted = overlay.hostedPresentation(at: identity.child(.ordinal(1)))
        guard painted != nil else { return base }
        return HostedPresentation(content: .overlay(base, painted))
    }
}

extension ScrollView: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .scroll(content.hostedPresentation(at: identity.child()), identity.scrollCoordinator))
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
        HostedPresentation(content: .picker(hostedPicker(at: identity)))
    }
}

extension TextField: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        HostedPresentation(content: .textField(self, value: text.wrappedValue))
    }
}

extension Button: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        guard var presentation = label.hostedPresentation(at: identity.child()) else { return nil }
        let rendered: HostedButtonLabel
        switch presentation.content {
        case .text(let text): rendered = .text(text)
        case .image(let image): rendered = .image(image)
        default: return nil
        }
        presentation.content = .button(rendered, checked: nil, action: action)
        return presentation
    }
}

extension Toggle: HostedView {
    fileprivate func presentation(at identity: HostedIdentity) -> HostedPresentation? {
        guard let label = label as? Text else { return nil }
        return HostedPresentation(content: .button(.text(label), checked: isOn.wrappedValue,
                                                   action: { isOn.wrappedValue.toggle() }))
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
        var child = identity.child()
        switch modifier {
        case .environment(let type, let object):
            child.environment.objects[type] = object
        case .id(let id):
            child = identity.child(.key(id))
        case .foreground(let foreground):
            child.foreground = foreground
            child.foregroundColor = nil
        case .foregroundColor(let color):
            child.foregroundColor = color.native
            child.foreground = nil
        default:
            break
        }
        guard var presentation = content.hostedPresentation(at: child) else { return nil }
        switch modifier {
        case .frame(let width, let height, let alignment):
            presentation.width = width ?? presentation.width
            presentation.height = height ?? presentation.height
            presentation.alignment = alignment
        case .accessibilityLabel(let label):
            presentation.label = label
        case .disabled(let disabled):
            presentation.disabled = presentation.disabled || disabled
        case .padding(let edges, let length):
            if edges.contains(.top) { presentation.padding.top += length; presentation.height? += length }
            if edges.contains(.leading) { presentation.padding.left += length; presentation.width? += length }
            if edges.contains(.bottom) { presentation.padding.bottom += length; presentation.height? += length }
            if edges.contains(.trailing) { presentation.padding.right += length; presentation.width? += length }
        case .fixedSize(let horizontal, let vertical):
            if case .text(var text) = presentation.content {
                text.wraps = !horizontal && vertical
                presentation.content = .text(text)
            }
        case .keyboardShortcut(let shortcut):
            presentation.shortcut = shortcut
        case .onAppear(let action):
            identity.state?.onAppear(at: identity.path, action)
        case .environment:
            break
        case .focused(let focus):
            _ = focus.isFocused() // Track the binding even when body only projects it.
            presentation.focus = focus
        case .tag(let tag):
            presentation.tag = tag
        case .foreground, .foregroundColor:
            break
        case .controlSize(let size):
            presentation.controlSize = size
        case .plainButton:
            presentation.borderless = true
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

extension View {
    func hostedPresentation(at identity: HostedIdentity = HostedIdentity(state: nil)) -> HostedPresentation? {
        if let leaf = self as? any HostedView { return leaf.presentation(at: identity) }
        guard Body.self != Never.self else { return nil }
        let view = ObjectIdentifier(Self.self)
        for (index, field) in Mirror(reflecting: self).children.enumerated() {
            (field.value as? any HostedEnvironmentProperty)?.bind(to: identity.environment)
            if let state = identity.state, let property = field.value as? any HostedStateProperty {
                let key = HostingStateContext.Key(path: identity.path, view: view, field: index)
                property.bind(to: state, key: key)
            }
        }
        return body.hostedPresentation(at: identity.child())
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
