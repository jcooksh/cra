import Foundation
import WinHost
#if os(Windows)
@_spi(WindowsDrawing) import CoreGraphics
import WinSDK
#endif

public final class NSCursor: Equatable {
    public enum Kind: CaseIterable {
        case arrow, resizeLeftRight, resizeUpDown, iBeam, pointingHand, crosshair, diagonalDown, diagonalUp, custom

        fileprivate var native: CraCursor {
            switch self {
            case .arrow, .custom: CraArrow
            case .resizeLeftRight: CraHorizontalResize
            case .resizeUpDown: CraVerticalResize
            case .iBeam: CraIBeam
            case .pointingHand: CraPointingHand
            case .crosshair: CraCrosshair
            case .diagonalDown: CraDiagonalDown
            case .diagonalUp: CraDiagonalUp
            }
        }
    }

    public enum FrameResizePosition { case top, left, bottom, right, topLeft, topRight, bottomLeft, bottomRight }
    public struct FrameResizeDirections: OptionSet {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let inward = Self(rawValue: 1)
        public static let outward = Self(rawValue: 2)
        public static let all: Self = [.inward, .outward]
    }

    public let kind: Kind
    private init(_ kind: Kind) { self.kind = kind }
    public static let arrow = NSCursor(.arrow)
    public static let resizeLeftRight = NSCursor(.resizeLeftRight)
    public static let resizeUpDown = NSCursor(.resizeUpDown)
    public static let iBeam = NSCursor(.iBeam)
    public static let pointingHand = NSCursor(.pointingHand)
    public static let openHand = NSCursor(.pointingHand)
    public static let closedHand = NSCursor(.pointingHand)
    public static let crosshair = NSCursor(.crosshair)
    private static let diagonalDown = NSCursor(.diagonalDown)
    private static let diagonalUp = NSCursor(.diagonalUp)

    public static func frameResize(position: FrameResizePosition, directions: FrameResizeDirections) -> NSCursor {
        // Standard Win32 resize handles are bidirectional.
        switch position {
        case .top, .bottom: .resizeUpDown
        case .left, .right: .resizeLeftRight
        case .topLeft, .bottomRight: diagonalDown
        case .topRight, .bottomLeft: diagonalUp
        }
    }

    private static let threadKey = "Cra.AppKit.currentCursor"
    private static let stackKey = "Cra.AppKit.cursorStack"
    private static let hiddenCountKey = "Cra.AppKit.cursorHiddenCount"
    public static var current: NSCursor { Thread.current.threadDictionary[threadKey] as? NSCursor ?? .arrow }

    private final class CursorStack { var items: [NSCursor] = [] }

    public func push() {
        let storage = Thread.current.threadDictionary
        let stack = storage[Self.stackKey] as? CursorStack ?? CursorStack()
        stack.items.append(Self.current)
        storage[Self.stackKey] = stack
        set()
    }

    public static func pop() {
        let storage = Thread.current.threadDictionary
        guard let stack = storage[stackKey] as? CursorStack, !stack.items.isEmpty else { return }
        let previous = stack.items.removeLast()
        if stack.items.isEmpty { storage.removeObject(forKey: stackKey) }
        previous.set()
    }

    public func set() {
        #if os(Windows)
        craApplyCursor(nativeCursor(scale: Self.scale(at: Self.screenPoint())))
        #endif
        Thread.current.threadDictionary[Self.threadKey] = self
    }

    public static func == (lhs: NSCursor, rhs: NSCursor) -> Bool {
        lhs === rhs || (lhs.kind != .custom && lhs.kind == rhs.kind)
    }

    #if os(Windows)
    public static func hide() {
        let thread = Thread.current.threadDictionary
        let count = thread[hiddenCountKey] as? Int ?? 0
        if count == 0 { _ = ShowCursor(false) }
        thread[hiddenCountKey] = count + 1
    }

    public static func unhide() {
        let thread = Thread.current.threadDictionary
        guard let count = thread[hiddenCountKey] as? Int, count > 0 else { return }
        if count == 1 {
            _ = ShowCursor(true)
            thread.removeObject(forKey: hiddenCountKey)
        } else {
            thread[hiddenCountKey] = count - 1
        }
    }

    private struct CursorImage {
        let image: NSImage
        let hotSpot: NSPoint
    }

    private final class OwnedCursor {
        let handle: UnsafeMutableRawPointer
        init(_ handle: UnsafeMutableRawPointer) { self.handle = handle }
        deinit { craDestroyWindowIcon(handle) }
    }

    private var source: CursorImage?
    private var customCursors: [CGFloat: OwnedCursor] = [:]

    public convenience init(image: NSImage, hotSpot: NSPoint) {
        self.init(.custom)
        source = CursorImage(image: image, hotSpot: hotSpot)
    }

    public var image: NSImage {
        bitmap?.image ?? NSImage(size: .zero, flipped: false) { _ in false }
    }

    public var hotSpot: NSPoint { bitmap?.hotSpot ?? .zero }

    public static var currentSystem: NSCursor? {
        var x: Int32 = 0
        var y: Int32 = 0
        guard let handle = craCurrentSystemCursor(&x, &y) else { return nil }
        let scale = scale(at: POINT(x: x, y: y))
        let kind = Kind.allCases.first { $0 != .custom && craBuiltinCursor($0.native) == handle } ?? .custom
        guard let source = snapshot(handle, scale: scale) else { return nil }
        let cursor = NSCursor(kind)
        cursor.source = source
        return cursor
    }

    private var bitmap: CursorImage? {
        if let source { return source }
        return craBuiltinCursor(kind.native).flatMap { Self.snapshot($0, scale: Self.scale(at: Self.screenPoint())) }
    }

    private func nativeCursor(scale: CGFloat) -> UnsafeMutableRawPointer? {
        if let handle = customCursors[scale]?.handle { return handle }
        if kind == .custom, let source, source.image.size.width > 0, source.image.size.height > 0,
           source.hotSpot.x.isFinite, source.hotSpot.y.isFinite {
            let hint = AffineTransform(m11: scale, m12: 0, m21: 0, m22: scale, tX: 0, tY: 0)
            if let bitmap = source.image.cgImage(forProposedRect: nil, context: nil, hints: [.ctm: hint]),
               bitmap.hasValidWindowsBitmap {
                let x = min(CGFloat(bitmap.width - 1), max(0, source.hotSpot.x / source.image.size.width * CGFloat(bitmap.width)))
                let y = min(CGFloat(bitmap.height - 1), max(0, source.hotSpot.y / source.image.size.height * CGFloat(bitmap.height)))
                let handle = bitmap.windowsBGRA.withUnsafeBytes {
                    craCreateImageCursor($0.bindMemory(to: UInt8.self).baseAddress, UInt32(bitmap.width), UInt32(bitmap.height),
                                         UInt32(x.rounded()), UInt32(y.rounded()))
                }
                if let handle {
                    customCursors[scale] = OwnedCursor(handle)
                    return handle
                }
            }
        }
        return craBuiltinCursor(kind.native)
    }

    private static func screenPoint() -> POINT {
        var point = POINT()
        _ = GetCursorPos(&point)
        return point
    }

    private static func scale(at point: POINT) -> CGFloat {
        let dpi = GetDpiForWindow(WindowFromPoint(point))
        return CGFloat(dpi > 0 ? dpi : max(GetDpiForSystem(), 96)) / 96
    }

    private static func snapshot(_ handle: UnsafeMutableRawPointer, scale: CGFloat) -> CursorImage? {
        var source = CraCursorImage()
        guard craReadCursorImage(handle, &source) != 0 else { return nil }
        defer { craFreeCursorImage(&source) }
        guard let pixels = source.pixels else { return nil }
        let width = Int(source.width)
        let height = Int(source.height)
        let image = CGImage(width: width, height: height, alphaInfo: .premultipliedFirst,
                            windowsBGRA: Data(bytes: pixels, count: width * height * 4))
        return CursorImage(image: NSImage(cgImage: image, size: NSSize(width: CGFloat(width) / scale,
                                                                     height: CGFloat(height) / scale)),
                           hotSpot: NSPoint(x: CGFloat(source.hotX) / scale, y: CGFloat(source.hotY) / scale))
    }
    #endif
}
