import Foundation
import WinSDK

extension String {
    func withWideCString<Result>(_ body: (LPCWSTR) throws -> Result) rethrows -> Result {
        try (Array(utf16) + [0]).withUnsafeBufferPointer { try body($0.baseAddress!) }
    }
}

func readWindowText(_ window: HWND) -> String {
    let size = GetWindowTextLengthW(window)
    guard size > 0 else { return "" }
    var value = [UInt16](repeating: 0, count: Int(size) + 1)
    let count = value.withUnsafeMutableBufferPointer { GetWindowTextW(window, $0.baseAddress, size + 1) }
    return String(decoding: value.prefix(Int(count)), as: UTF16.self)
}

struct Bounds {
    var x: Int32
    var y: Int32
    var width: Int32
    var height: Int32

    var rect: RECT { RECT(left: x, top: y, right: x + width, bottom: y + height) }

    func contains(x px: Int32, y py: Int32) -> Bool {
        px >= x && px < x + width && py >= y && py < y + height
    }

    func insetBy(dx: Int32, dy: Int32) -> Bounds {
        Bounds(x: x + dx, y: y + dy, width: max(0, width - 2 * dx), height: max(0, height - 2 * dy))
    }
}

struct WinColor {
    var red: UInt8
    var green: UInt8
    var blue: UInt8

    init(_ value: UInt32) {
        red = UInt8((value >> 16) & 255)
        green = UInt8((value >> 8) & 255)
        blue = UInt8(value & 255)
    }

    init(red: UInt8, green: UInt8, blue: UInt8) {
        (self.red, self.green, self.blue) = (red, green, blue)
    }

    init(hex: String) {
        self.init(UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x1C242B)
    }

    var colorRef: COLORREF { UInt32(red) | (UInt32(green) << 8) | (UInt32(blue) << 16) }

    func blended(with color: WinColor, opacity: Double) -> WinColor {
        let weight = min(1, max(0, opacity))
        func blend(_ a: UInt8, _ b: UInt8) -> UInt8 { UInt8((Double(a) * (1 - weight) + Double(b) * weight).rounded()) }
        return WinColor(red: blend(red, color.red), green: blend(green, color.green), blue: blend(blue, color.blue))
    }
}

struct WinPainter {
    let context: HDC

    func fill(_ bounds: Bounds, _ color: WinColor) {
        var rect = bounds.rect
        let brush = CreateSolidBrush(color.colorRef)
        defer { _ = DeleteObject(brush) }
        _ = FillRect(context, &rect, brush)
    }

    func rounded(_ bounds: Bounds, radius: Int32, color: WinColor, circle: Bool = false) {
        let brush = CreateSolidBrush(color.colorRef)
        let previous = SelectObject(context, brush)
        let oldPen = SelectObject(context, GetStockObject(Int32(NULL_PEN)))
        let rect = bounds.rect
        if circle {
            _ = Ellipse(context, rect.left, rect.top, rect.right, rect.bottom)
        } else {
            _ = RoundRect(context, rect.left, rect.top, rect.right, rect.bottom, radius * 2, radius * 2)
        }
        _ = SelectObject(context, oldPen)
        _ = SelectObject(context, previous)
        _ = DeleteObject(brush)
    }

    func write(_ string: String, in bounds: Bounds, color: WinColor, font: HFONT?, centered: Bool = false) {
        let previous = font.map { SelectObject(context, $0) }
        _ = SetBkMode(context, Int32(TRANSPARENT))
        _ = SetTextColor(context, color.colorRef)
        var region = bounds.rect
        let alignment = centered ? UInt32(DT_CENTER) : UInt32(DT_LEFT)
        _ = string.withWideCString {
            DrawTextW(context, $0, -1, &region, alignment | UInt32(DT_SINGLELINE) | UInt32(DT_VCENTER) |
                UInt32(DT_END_ELLIPSIS) | UInt32(DT_NOPREFIX))
        }
        if let previous { _ = SelectObject(context, previous) }
    }

    static func font(size: Int32, weight: Int32 = 400) -> HFONT? {
        "Segoe UI".withWideCString {
            CreateFontW(-size, 0, 0, 0, weight, 0, 0, 0, UInt32(DEFAULT_CHARSET), UInt32(OUT_DEFAULT_PRECIS),
                UInt32(CLIP_DEFAULT_PRECIS), UInt32(CLEARTYPE_QUALITY), UInt32(DEFAULT_PITCH), $0)
        }
    }
}
