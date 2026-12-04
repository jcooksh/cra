import CraCompression
import Foundation

extension NSData {
    public enum CompressionAlgorithm { case zlib }

    public func compressed(using algorithm: CompressionAlgorithm) throws -> NSData {
        try rawDeflate(decompress: false)
    }

    public func decompressed(using algorithm: CompressionAlgorithm) throws -> NSData {
        try rawDeflate(decompress: true)
    }

    /// NSData's .zlib format is raw DEFLATE, with no zlib header or checksum.
    private func rawDeflate(decompress: Bool) throws -> NSData {
        var output: UnsafeMutablePointer<UInt8>?
        var outputLength = 0
        let status = craRawDeflate(bytes.assumingMemoryBound(to: UInt8.self), length, decompress,
                                   &output, &outputLength)
        guard status == 0, let output else {
            throw CocoaError(decompress ? .fileReadCorruptFile : .fileWriteUnknown)
        }
        defer { craFreeDeflateBuffer(output) }
        return NSData(bytes: output, length: outputLength)
    }
}
