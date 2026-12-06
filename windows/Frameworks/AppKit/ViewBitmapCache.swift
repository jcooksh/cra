#if os(Windows)
@_spi(WindowsDrawing) import CoreGraphics
import Foundation
import WinSDK

public extension NSView {
    @MainActor func bitmapImageRepForCachingDisplay(in rect: NSRect) -> NSBitmapImageRep? {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 1
        guard let pixels = LayerRasterSize(rect.size, transform: CGAffineTransform(scaleX: scale, y: scale), rounding: .up),
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels.width, pixelsHigh: pixels.height,
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32) else { return nil }
        rep.size = NSSize(width: CGFloat(pixels.width) / scale, height: CGFloat(pixels.height) / scale)
        return rep
    }

    @MainActor func cacheDisplay(in rect: NSRect, to rep: NSBitmapImageRep) {
        guard rect.width > 0, rect.height > 0, rect.origin.x.isFinite, rect.origin.y.isFinite,
              let output = rep.context?.bitmapDrawingContext() else { return }
        layoutSubtreeIfNeeded()
        guard let geometry = backingGeometry()?.transform else { return }
        let determinant = geometry.a * geometry.d - geometry.b * geometry.c
        guard determinant.isFinite, determinant != 0 else { return }
        var relative = geometry.inverted()
        if isFlipped {
            relative = relative.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: rect.minY + rect.maxY))
        }
        let scale = max(CGFloat(rep.pixelsWide) / rep.size.width, CGFloat(rep.pixelsHigh) / rep.size.height)
        guard let image = NSGraphicsContext.renderViewBitmap(self, in: rect, scale: scale, windowTransform: relative,
                                                             rounding: .up, drawControl: paintCachedNativeControl) else { return }
        let destination = NSRect(x: 0, y: 0, width: rep.pixelsWide, height: rep.pixelsHigh)
        output.clear(destination)
        output.draw(image, in: destination)
    }
}

// GDI paints text and control chrome into opaque device contexts. Recover its
// coverage from black and white mattes so a drag preview can retain alpha.
func rasterizeControlBitmap(width: Int, height: Int, draw: (UnsafeMutableRawPointer) -> Void) -> Data? {
    guard let dc = CreateCompatibleDC(nil) else { return nil }
    defer { _ = DeleteDC(dc) }
    var info = BITMAPINFO()
    info.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
    info.bmiHeader.biWidth = LONG(width)
    info.bmiHeader.biHeight = -LONG(height)
    info.bmiHeader.biPlanes = 1
    info.bmiHeader.biBitCount = 32
    info.bmiHeader.biCompression = DWORD(BI_RGB)
    var raw: UnsafeMutableRawPointer?
    guard let bitmap = CreateDIBSection(dc, &info, UINT(DIB_RGB_COLORS), &raw, nil, 0) else { return nil }
    defer { _ = DeleteObject(bitmap) }
    guard let raw, let previous = SelectObject(dc, bitmap), previous != HGDIOBJ(bitPattern: -1) else { return nil }
    defer { _ = SelectObject(dc, previous) }

    let count = width * height * 4
    let bytes = raw.assumingMemoryBound(to: UInt8.self)
    let words = raw.assumingMemoryBound(to: UInt32.self)
    for offset in 0..<(width * height) { words[offset] = 0xFF000000 }
    draw(UnsafeMutableRawPointer(dc))
    GdiFlush()
    var raster = Data(bytes: raw, count: count)
    for offset in 0..<(width * height) { words[offset] = 0xFFFFFFFF }
    draw(UnsafeMutableRawPointer(dc))
    GdiFlush()

    raster.withUnsafeMutableBytes { (black: UnsafeMutableRawBufferPointer) in
        for offset in stride(from: 0, to: count, by: 4) {
            let difference = min(Int(bytes[offset]) - Int(black[offset]),
                                 Int(bytes[offset + 1]) - Int(black[offset + 1]),
                                 Int(bytes[offset + 2]) - Int(black[offset + 2]))
            let opacity = UInt8(clamping: 255 - difference)
            black[offset + 3] = opacity
            for channel in 0..<3 { black[offset + channel] = min(black[offset + channel], opacity) }
        }
    }
    return raster
}
#endif
