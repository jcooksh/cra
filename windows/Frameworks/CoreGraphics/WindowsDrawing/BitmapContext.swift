#if os(Windows)
import Foundation
import CraCoreDrawing

public enum CGImageAlphaInfo: UInt32 {
    case none = 0
    case premultipliedLast = 1
    case premultipliedFirst = 2
    case last = 3
    case first = 4
    case noneSkipLast = 5
    case noneSkipFirst = 6
    case alphaOnly = 7
}

public struct CGBitmapInfo: OptionSet, Sendable {
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }

    public static let alphaInfoMask = Self(rawValue: 0x1F)
    public static let byteOrderMask = Self(rawValue: 0x7000)
    public static let byteOrderDefault: Self = []
    public static let byteOrder32Little = Self(rawValue: 0x2000)
    public static let byteOrder32Big = Self(rawValue: 0x4000)
}

/// An sRGB bitmap rendered through the same GDI+ command backend as an HWND.
final class WindowsBitmapContext {
    let width: Int
    let height: Int
    let bytesPerRow: Int
    private let pixelOrder: CraGraphicsPixelOrder
    private let memory: UnsafeMutableRawPointer
    private let ownsMemory: Bool
    private let canvas: WindowsCoreGraphics.Canvas
    private var layerDepth = 0
    private var dirty = false
    private var exposed = false

    init?(data: UnsafeMutableRawPointer?, width: Int, height: Int, bitsPerComponent: Int,
          bytesPerRow: Int, space: CGColorSpace, bitmapInfo: UInt32) {
        guard bitsPerComponent == 8, space.name == CGColorSpace.sRGB,
              (1...16_777_216).contains(width), (1...16_777_216).contains(height),
              width * height <= 16_777_216,
              let order = Self.pixelOrder(for: bitmapInfo) else { return nil }
        let stride = bytesPerRow == 0 ? width * 4 : bytesPerRow
        guard stride >= width * 4, stride <= 268_435_456 / height,
              let handle = craGraphicsCreateBitmap(Int32(width), Int32(height)) else { return nil }

        self.width = width
        self.height = height
        self.bytesPerRow = stride
        pixelOrder = order
        canvas = WindowsCoreGraphics.Canvas(bitmap: handle)
        ownsMemory = data == nil
        if let data {
            memory = data
        } else {
            memory = UnsafeMutableRawPointer.allocate(byteCount: stride * height, alignment: MemoryLayout<UInt32>.alignment)
            memory.initializeMemory(as: UInt8.self, repeating: 0, count: stride * height)
        }
        guard transfer(intoCanvas: true) else { return nil }
    }

    deinit { if ownsMemory { memory.deallocate() } }

    var data: UnsafeMutableRawPointer? {
        guard synchronize() else { return nil }
        exposed = true
        return memory
    }

    func makeImage() -> CGImage? {
        guard layerDepth == 0, !canvas.failed, let handle = canvas.handle else { return nil }
        if !dirty && (exposed || !ownsMemory) {
            guard transfer(intoCanvas: true) else { return nil }
        }
        var pixels = Data(count: width * height * 4)
        let order = CraGraphicsPixelOrder(red: 2, green: 1, blue: 0, alpha: 3, opaque: 0)
        let copied = pixels.withUnsafeMutableBytes {
            craGraphicsTransferBitmap(handle, $0.baseAddress, Int32(width * 4), order, 0) != 0
        }
        guard copied else { return nil }
        return CGImage(width: width, height: height, alphaInfo: .premultipliedFirst, windowsBGRA: pixels)
    }

    func consume(_ command: CGDrawingCommand) {
        guard !canvas.failed else { return }
        if layerDepth == 0 && !dirty && (exposed || !ownsMemory) {
            guard transfer(intoCanvas: true) else { return }
        }
        canvas.consume(command)
        guard !canvas.failed else { return }
        switch command {
        case .beginTransparencyLayer:
            layerDepth += 1
            return
        case .endTransparencyLayer:
            layerDepth -= 1
        case .draw, .bitmapBGRA:
            break
        }
        guard layerDepth == 0 else { return }
        dirty = true
        if exposed || !ownsMemory { _ = synchronize() }
    }

    private func synchronize() -> Bool {
        if canvas.failed { return false }
        if dirty {
            guard transfer(intoCanvas: false) else { return false }
            dirty = false
        }
        return true
    }

    private func transfer(intoCanvas: Bool) -> Bool {
        guard let handle = canvas.handle, !canvas.failed else { return false }
        return craGraphicsTransferBitmap(handle, memory, Int32(bytesPerRow), pixelOrder, intoCanvas ? 1 : 0) != 0
    }

    private static func pixelOrder(for bitmapInfo: UInt32) -> CraGraphicsPixelOrder? {
        let alphaMask = CGBitmapInfo.alphaInfoMask.rawValue
        let byteMask = CGBitmapInfo.byteOrderMask.rawValue
        guard bitmapInfo & ~(alphaMask | byteMask) == 0,
              let alpha = CGImageAlphaInfo(rawValue: bitmapInfo & alphaMask) else { return nil }
        let byteOrder = CGBitmapInfo(rawValue: bitmapInfo & byteMask)
        guard byteOrder == .byteOrderDefault || byteOrder == .byteOrder32Big || byteOrder == .byteOrder32Little else { return nil }

        let first: Bool
        let opaque: Bool
        switch alpha {
        case .premultipliedFirst: first = true; opaque = false
        case .premultipliedLast: first = false; opaque = false
        case .noneSkipFirst: first = true; opaque = true
        case .noneSkipLast: first = false; opaque = true
        default: return nil
        }
        func index(_ value: Int32) -> Int32 { byteOrder == .byteOrder32Little ? 3 - value : value }
        let red: Int32 = first ? 1 : 0
        return CraGraphicsPixelOrder(red: index(red), green: index(red + 1), blue: index(red + 2),
                                     alpha: index(first ? 0 : 3), opaque: opaque ? 1 : 0)
    }
}
#endif
