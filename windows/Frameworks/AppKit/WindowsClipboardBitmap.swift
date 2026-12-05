#if os(Windows)
import Foundation
import WinSDK

enum WindowsClipboardBitmap {
    static func file(from dib: Data) -> Data? {
        guard dib.count >= 12, dib.count <= 256 * 1024 * 1024 else { return nil }
        let headerSize = Int(dib.unsigned32(at: 0))
        let paletteCount: Int
        let paletteStride: Int
        let masks: Int
        if headerSize == 12 {
            let bits = Int(dib.unsigned16(at: 10))
            guard [1, 4, 8, 24].contains(bits) else { return nil }
            paletteCount = bits <= 8 ? 1 << bits : 0
            paletteStride = 3
            masks = 0
        } else {
            guard [40, 52, 56, 108, 124].contains(headerSize), dib.count >= headerSize else { return nil }
            let bits = Int(dib.unsigned16(at: 14))
            let compression = dib.unsigned32(at: 16)
            let used = Int(dib.unsigned32(at: 32))
            guard [0, 1, 4, 8, 16, 24, 32].contains(bits) else { return nil }
            // A linked color profile is a filename supplied by the clipboard, which must not be opened.
            guard headerSize != 124 || dib.unsigned32(at: 56) != 0x4C494E4B else { return nil }
            paletteCount = used == 0 && bits > 0 && bits <= 8 ? 1 << bits : used
            paletteStride = 4
            masks = headerSize == 40 ? (compression == 3 ? 12 : compression == 6 ? 16 : 0) : 0
        }
        let pixelStart = headerSize + paletteCount * paletteStride + masks
        guard pixelStart < dib.count else { return nil }
        var file = Data([0x42, 0x4d])
        file.appendLittleEndian(UInt32(dib.count + 14))
        file.appendLittleEndian(UInt32(0))
        file.appendLittleEndian(UInt32(pixelStart + 14))
        file.append(dib)
        return file
    }

    static func makeDIB(fromBGRA pixels: Data, width: Int, height: Int) -> Data? {
        guard width > 0, height > 0, width <= 16384, height <= 16384,
              width * height <= (256 * 1024 * 1024 - 40) / 4,
              pixels.count == width * height * 4 else { return nil }
        // Native BMP consumers get opaque sRGB and the PNG representation
        // carries full alpha. Strip the premultiplied alpha over white.
        let stride = (width * 3 + 3) & ~3
        var info = BITMAPINFOHEADER()
        info.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
        info.biWidth = Int32(width)
        info.biHeight = -Int32(height)
        info.biPlanes = 1
        info.biBitCount = 24
        info.biSizeImage = DWORD(stride * height)
        var data = withUnsafeBytes(of: &info) { Data($0) }
        var rows = Data(count: stride * height)
        rows.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
            pixels.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                for y in 0..<height {
                    for x in 0..<width {
                        let input = (y * width + x) * 4
                        let output = y * stride + x * 3
                        let white = 255 - Int(src[input + 3])
                        for channel in 0..<3 {
                            out[output + channel] = UInt8(clamping: Int(src[input + channel]) + white)
                        }
                    }
                }
            }
        }
        data.append(rows)
        return data
    }
}

extension Data {
    func unsigned16(at offset: Int) -> UInt16 {
        withUnsafeBytes { UInt16(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt16.self)) }
    }

    func unsigned32(at offset: Int) -> UInt32 {
        withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
    }

    mutating func appendLittleEndian<T: FixedWidthInteger>(_ value: T) {
        var littleEndian = value.littleEndian
        Swift.withUnsafeBytes(of: &littleEndian) { append(contentsOf: $0) }
    }
}
#endif
