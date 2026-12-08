import CoreGraphics
import Dispatch
import Foundation
import WinHost

public final class AVURLAsset: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public func loadTracks(withMediaType mediaType: AVMediaType) async throws -> [AVAssetTrack] {
        guard mediaType == .video, url.isFileURL else { throw CocoaError(.featureUnsupported) }
        let location = url
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var metadata = CraVideoMetadata()
                let found = location.withUnsafeFileSystemRepresentation { path in
                    guard let path else { return false }
                    return String(cString: path).withCString(encodedAs: UTF16.self) {
                        craReadVideoMetadata($0, &metadata) != 0
                    }
                }
                if found {
                    continuation.resume(returning: [AVAssetTrack(metadata)])
                } else {
                    continuation.resume(throwing: CocoaError(.fileReadUnknown))
                }
            }
        }
    }
}

public struct AVAssetTrackProperty<Value: Sendable>: Sendable {
    fileprivate let read: @Sendable (AVAssetTrack) -> Value
}

public extension AVAssetTrackProperty where Value == CGSize {
    static var naturalSize: Self { Self { $0.size } }
}

public extension AVAssetTrackProperty where Value == CGAffineTransform {
    static var preferredTransform: Self { Self { $0.transform } }
}

public struct AVAssetTrack: Sendable {
    fileprivate let size: CGSize
    fileprivate let transform: CGAffineTransform

    fileprivate init(_ metadata: CraVideoMetadata) {
        size = CGSize(width: Int(metadata.width), height: Int(metadata.height))
        let width = size.width, height = size.height
        switch metadata.rotation {
        case 90: transform = CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: height, ty: 0)
        case 180: transform = CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: width, ty: height)
        case 270: transform = CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: width)
        default: transform = .identity
        }
    }

    public func load<Value>(_ property: AVAssetTrackProperty<Value>) async throws -> Value { property.read(self) }
}
