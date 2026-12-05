#if os(Windows)
@_spi(WindowsDrawing) import CoreGraphics
import WinSDK

/// Win32 borrows each hbmpItem until its row is deleted or its menu is destroyed.
final class WindowsMenuImages {
    private let scale: CGFloat
    private var bitmaps: [HBITMAP] = []

    init(dpi: UInt32) { scale = CGFloat(dpi == 0 ? 96 : dpi) / 96 }

    deinit { release() }

    func release() {
        for bitmap in bitmaps { _ = DeleteObject(bitmap) }
        bitmaps.removeAll()
    }

    func set(_ image: NSImage?, enabled: Bool, in menu: HMENU, at position: Int32) {
        guard let image, position >= 0, let bitmap = render(image, enabled: enabled) else { return }
        var info = MENUITEMINFOW()
        info.cbSize = UINT(MemoryLayout<MENUITEMINFOW>.size)
        info.fMask = UINT(MIIM_BITMAP)
        info.hbmpItem = bitmap
        if SetMenuItemInfoW(menu, UINT(position), true, &info) { bitmaps.append(bitmap) }
        else { _ = DeleteObject(bitmap) }
    }

    private func render(_ image: NSImage, enabled: Bool) -> HBITMAP? {
        let size = image.size
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return nil }
        // Limit per-row allocations while retaining the image's aspect ratio.
        let rasterScale = min(scale, 256 / max(size.width, size.height))
        let width = Int((size.width * rasterScale).rounded(.up))
        let height = Int((size.height * rasterScale).rounded(.up))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue |
                                          CGImageAlphaInfo.premultipliedFirst.rawValue) else { return nil }
        let color = GetSysColor(enabled ? COLOR_MENUTEXT : COLOR_GRAYTEXT)
        let tint = NSColor(red: CGFloat(color & 255) / 255,
                           green: CGFloat((color >> 8) & 255) / 255,
                           blue: CGFloat((color >> 16) & 255) / 255, alpha: 1)
        context.scaleBy(x: CGFloat(width) / size.width, y: CGFloat(height) / size.height)
        NSGraphicsContext.withCurrent(context) {
            image.draw(in: CGRect(origin: .zero, size: size), tint: tint)
        }
        guard let raster = context.makeImage(), raster.hasValidWindowsBitmap else { return nil }

        var dib = BITMAPINFO()
        dib.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
        dib.bmiHeader.biWidth = LONG(width)
        dib.bmiHeader.biHeight = -LONG(height)
        dib.bmiHeader.biPlanes = 1
        dib.bmiHeader.biBitCount = 32
        dib.bmiHeader.biCompression = DWORD(BI_RGB)
        var bits: UnsafeMutableRawPointer?
        guard let bitmap = CreateDIBSection(nil, &dib, UINT(DIB_RGB_COLORS), &bits, nil, 0) else { return nil }
        guard let bits else {
            _ = DeleteObject(bitmap)
            return nil
        }
        raster.windowsBGRA.copyBytes(to: bits.assumingMemoryBound(to: UInt8.self), count: width * height * 4)
        if !enabled && !image.isTemplate {
            let pixels = bits.assumingMemoryBound(to: UInt8.self)
            for offset in stride(from: 0, to: width * height * 4, by: 4) {
                // The channels are premultiplied. Keep coverage while removing color.
                let gray = UInt8((29 * Int(pixels[offset]) + 150 * Int(pixels[offset + 1])
                                 + 77 * Int(pixels[offset + 2])) / 256)
                pixels[offset] = gray
                pixels[offset + 1] = gray
                pixels[offset + 2] = gray
            }
        }
        return bitmap
    }
}
#endif
