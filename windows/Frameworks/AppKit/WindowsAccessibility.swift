import Foundation
import WinHost

public enum NSAccessibilityPriorityLevel: Int, Sendable {
    case low = 10
    case medium = 50
    case high = 90
}

public final class NSAccessibilityCustomAction: NSObject {
    public var name: String
    public var handler: (() -> Bool)?
    public weak var target: AnyObject?
    public var selector: Selector?

    public init(name: String, handler: (() -> Bool)?) {
        self.name = name
        self.handler = handler
        super.init()
    }

    public init(name: String, target: AnyObject?, selector: Selector?) {
        self.name = name
        self.target = target
        self.selector = selector
        super.init()
    }
}

public enum NSAccessibility {
    public enum Role: String, Sendable {
        case group, button, checkBox, popUpButton, staticText, textField, image, link, row, scrollArea, toolbar, progressIndicator
        case menu, menuItem, slider, window, sheet, dialog, table, outline, cell, tabGroup, radioButton, radioGroup
        case splitGroup, splitter, list, menuBar, menuBarItem, unknown

        var native: CraAXRole {
            switch self {
            case .group: CraAXGroup
            case .button: CraAXButton
            case .menu: CraAXMenu
            case .menuItem: CraAXMenuItem
            case .checkBox: CraAXCheckBox
            case .popUpButton: CraAXPopUpButton
            case .staticText: CraAXStaticText
            case .textField: CraAXTextField
            case .image: CraAXImage
            case .link: CraAXLink
            case .row: CraAXRow
            case .scrollArea: CraAXScrollArea
            case .toolbar: CraAXToolbar
            case .progressIndicator: CraAXProgressIndicator
            default: CraAXGroup
            }
        }

        var pressable: Bool {
            switch self {
            case .button, .checkBox, .popUpButton, .link, .menuItem: true
            default: false
            }
        }
    }

    public struct Subrole: RawRepresentable, Equatable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public static let standardWindow = Self("AXStandardWindow")
        public static let dialog = Self("AXDialog")
        public static let systemDialog = Self("AXSystemDialog")
        public static let floatingWindow = Self("AXFloatingWindow")
        public static let systemFloatingWindow = Self("AXSystemFloatingWindow")
        public static let unknown = Self("AXUnknown")
        public static let closeButton = Self("AXCloseButton")
        public static let minimizeButton = Self("AXMinimizeButton")
        public static let zoomButton = Self("AXZoomButton")
        public static let fullScreenButton = Self("AXFullScreenButton")
        public static let tab = Self("AXTabButton")
        public static let textAttachment = Self("AXTextAttachment")
    }

    public struct Attribute: RawRepresentable, Equatable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public static let role = Self("AXRole")
        public static let subrole = Self("AXSubrole")
        public static let roleDescription = Self("AXRoleDescription")
        public static let title = Self("AXTitle")
        public static let description = Self("AXDescription")
        public static let value = Self("AXValue")
        public static let help = Self("AXHelp")
        public static let children = Self("AXChildren")
        public static let identifier = Self("AXIdentifier")
        public static let position = Self("AXPosition")
        public static let size = Self("AXSize")
        public static let frame = Self("AXFrame")
        public static let hidden = Self("AXHidden")
        public static let closeButton = Self("AXCloseButton")
        public static let minimizeButton = Self("AXMinimizeButton")
        public static let enabled = Self("AXEnabled")
        public static let focused = Self("AXFocused")
        public static let selectedText = Self("AXSelectedText")
        public static let selectedTextRange = Self("AXSelectedTextRange")
        public static let numberOfCharacters = Self("AXNumberOfCharacters")
    }

    public struct Notification: RawRepresentable, Equatable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public static let announcementRequested = Self("AXAnnouncementRequested")
        public static let valueChanged = Self("AXValueChanged")
        public static let focusedUIElementChanged = Self("AXFocusedUIElementChanged")
        public static let layoutChanged = Self("AXLayoutChanged")
        public static let uiElementDestroyed = Self("AXUIElementDestroyed")
        public static let titleChanged = Self("AXTitleChanged")
    }

    public struct NotificationUserInfoKey: RawRepresentable, Equatable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }
        public static let announcement = Self("AXAnnouncementKey")
        public static let priority = Self("AXPriorityKey")
    }

    public static func post(element: Any, notification: Notification,
                            userInfo: [NotificationUserInfoKey: Any]? = nil) {}
}

@preconcurrency @MainActor
public protocol NSAccessibilityProtocol: AnyObject {
    func isAccessibilityElement() -> Bool
    func isAccessibilityHidden() -> Bool
    func accessibilityRole() -> NSAccessibility.Role?
    func accessibilitySubrole() -> NSAccessibility.Subrole?
    func accessibilityRoleDescription() -> String?
    func accessibilityTitle() -> String?
    func accessibilityLabel() -> String?
    func accessibilityHelp() -> String?
    func accessibilityValue() -> Any?
    func accessibilityIdentifier() -> String
    func accessibilityChildren() -> [Any]?
    func accessibilityCustomActions() -> [NSAccessibilityCustomAction]?
    func accessibilityCloseButton() -> Any?
    func accessibilityMinimizeButton() -> Any?
    func accessibilityFrame() -> NSRect
    func isAccessibilityEnabled() -> Bool
    func isAccessibilitySelected() -> Bool
    func isAccessibilityExpanded() -> Bool
    func setAccessibilityElement(_ value: Bool)
    func setAccessibilityRole(_ role: NSAccessibility.Role?)
    func setAccessibilitySubrole(_ subrole: NSAccessibility.Subrole?)
    func setAccessibilityRoleDescription(_ description: String?)
    func setAccessibilityTitle(_ title: String?)
    func setAccessibilityLabel(_ label: String?)
    func setAccessibilityHelp(_ help: String?)
    func setAccessibilityValue(_ value: Any?)
    func setAccessibilityIdentifier(_ identifier: String?)
    func setAccessibilityChildren(_ children: [Any]?)
    func setAccessibilityCustomActions(_ actions: [NSAccessibilityCustomAction]?)
    func setAccessibilityEnabled(_ enabled: Bool)
    func setAccessibilitySelected(_ selected: Bool)
    func setAccessibilityExpanded(_ expanded: Bool)
    func accessibilityPerformPress() -> Bool
    func accessibilityAttributeValue(_ attribute: NSAccessibility.Attribute) -> Any?
    func accessibilityIsAttributeSettable(_ attribute: NSAccessibility.Attribute) -> Bool
}

public extension NSAccessibilityProtocol {
    func isAccessibilityHidden() -> Bool { false }
    func accessibilityCloseButton() -> Any? { nil }
    func accessibilityMinimizeButton() -> Any? { nil }
    func accessibilityFrame() -> NSRect { .zero }
    func accessibilityIsAttributeSettable(_ attribute: NSAccessibility.Attribute) -> Bool { false }
}

@MainActor
final class WindowsAccessibility {
    private final class Reference {
        weak var view: NSView?
        let id: Int32

        init(view: NSView, id: Int32) {
            self.view = view
            self.id = id
        }
    }

    private weak var window: NSWindow?
    private var nextID: Int32 = 1
    private var references: [ObjectIdentifier: Reference] = [:]
    private var current: [Int32: Reference] = [:]

    init(window: NSWindow) { self.window = window }

    func install(on handle: UnsafeMutableRawPointer) {
        craInstallAccessibility(handle, Unmanaged.passUnretained(self).toOpaque(), { context, writer, visit in
            guard let context, let writer, let visit else { return }
            MainActor.assumeIsolated {
                Unmanaged<WindowsAccessibility>.fromOpaque(context).takeUnretainedValue().snapshot(writer: writer, visit: visit)
            }
        }, { context, id, focus in
            guard let context else { return 0 }
            return MainActor.assumeIsolated {
                Unmanaged<WindowsAccessibility>.fromOpaque(context).takeUnretainedValue().perform(id, focus: focus != 0) ? 1 : 0
            }
        })
    }

    private func snapshot(writer: UnsafeMutableRawPointer, visit: CraAXVisit) {
        guard let window, let content = window.contentView else { return }
        content.layoutSubtreeIfNeeded()
        current.removeAll(keepingCapacity: true)
        references = references.filter { $0.value.view != nil }
        let responder = window.isKeyWindow ? window.firstResponder : nil
        let focused = (responder as? NSTextView)?.field ?? responder as? NSView
        let scale = window.backingScaleFactor
        walk(content, parent: 0)

        func walk(_ view: NSView, parent: Int32) {
            guard !view.isHidden, !view.accessibilityHiddenFromTree, view.alphaValue > 0 else { return }
            var parent = parent
            if view.isAccessibilityElement(), let role = view.accessibilityRole() {
                let key = ObjectIdentifier(view)
                let reference: Reference
                if let existing = references[key], existing.view === view {
                    reference = existing
                } else {
                    guard nextID < Int32.max else { return }
                    reference = Reference(view: view, id: nextID)
                    references[key] = reference
                    nextID += 1
                }
                current[reference.id] = reference
                var flags: UInt32 = 0
                if !view.isAccessibilityEnabled() { flags |= UInt32(CraAXDisabled) }
                if view.isAccessibilitySelected() { flags |= UInt32(CraAXSelected) }
                if let button = view as? NSButton, button.buttonType == .switch, button.state == .on {
                    flags |= UInt32(CraAXChecked)
                }
                if view.acceptsFirstResponder { flags |= UInt32(CraAXFocusable) }
                if focused === view { flags |= UInt32(CraAXFocused) }
                let visible = view.visibleRect
                if visible.isEmpty { flags |= UInt32(CraAXOffscreen) }
                if let field = view as? NSTextField, !field.isEditable { flags |= UInt32(CraAXReadOnly) }
                if role.pressable { flags |= UInt32(CraAXPressable) }
                let rect = view.convert(visible.isEmpty ? view.bounds : visible, to: nil)
                let name = view.accessibilityLabel() ?? (view.combinesAccessibilityChildren ? combinedName(view) : "")
                let label = Array(name.utf16) + [0]
                let help = Array((view.accessibilityHelp() ?? "").utf16) + [0]
                let rawValue = view.accessibilityValue()
                let value = Array((rawValue as? String ?? (rawValue as? NSNumber)?.stringValue ?? "").utf16) + [0]
                label.withUnsafeBufferPointer { label in
                    value.withUnsafeBufferPointer { value in
                        help.withUnsafeBufferPointer { help in
                            var row = CraAXElement(id: reference.id, parent: parent, role: role.native, flags: flags,
                                                   left: pixels(rect.minX), top: pixels(window.frame.height - rect.maxY),
                                                   width: pixels(rect.width), height: pixels(rect.height),
                                                   label: label.baseAddress, value: value.baseAddress, help: help.baseAddress)
                            visit(writer, &row)
                        }
                    }
                }
                parent = reference.id
            }
            guard !view.combinesAccessibilityChildren else { return }
            for child in view.subviews { walk(child, parent: parent) }
        }

        func combinedName(_ view: NSView) -> String {
            view.subviews.flatMap { labels(in: $0) }.joined(separator: ", ")
        }

        func labels(in view: NSView) -> [String] {
            guard !view.isHidden, !view.accessibilityHiddenFromTree, view.alphaValue > 0 else { return [] }
            if view.isAccessibilityElement(), let label = view.accessibilityLabel(), !label.isEmpty { return [label] }
            return view.subviews.flatMap { labels(in: $0) }
        }

        func pixels(_ points: CGFloat) -> Int32 {
            let value = (points * scale).rounded()
            guard value.isFinite else { return 0 }
            return Int32(min(CGFloat(Int32.max / 2), max(CGFloat(Int32.min / 2), value)))
        }
    }

    private func perform(_ id: Int32, focus: Bool) -> Bool {
        guard let window, let view = current[id]?.view, view.window === window,
              !view.isHiddenOrHasHiddenAncestor, view.isAccessibilityEnabled() else { return false }
        if focus {
            _ = view.scrollToVisible(view.bounds)
            window.makeKey()
            return window.makeFirstResponder(view)
        }
        return view.accessibilityPerformPress()
    }
}
