import Foundation
@_spi(WindowsDrawing) import AppKit
import CraDrawing
import CraThumbnailSupport

public final class QLThumbnailRepresentation {
    public let nsImage: NSImage

    fileprivate init(image: NSImage) {
        nsImage = image
    }
}

public final class QLThumbnailGenerator {
    public static let shared = QLThumbnailGenerator()

    public struct Request {
        public struct RepresentationTypes: OptionSet {
            public let rawValue: UInt

            public init(rawValue: UInt) {
                self.rawValue = rawValue
            }

            public static let thumbnail = Self(rawValue: 1 << 2)
        }

        fileprivate let fileURL: URL
        fileprivate let size: CGSize
        fileprivate let scale: CGFloat
        fileprivate let representationTypes: RepresentationTypes

        public init(fileAt url: URL, size: CGSize, scale: CGFloat, representationTypes: RepresentationTypes) {
            fileURL = url
            self.size = size
            self.scale = scale
            self.representationTypes = representationTypes
        }
    }

    // Shell extraction may block while a thumbnail provider runs.
    private let worker = DispatchQueue(label: "com.cra.shell-thumbnail", qos: .utility)

    public func generateBestRepresentation(for request: Request,
                                           completion: @escaping (QLThumbnailRepresentation?, Error?) -> Void) {
        worker.async {
            let result = Self.generate(request)
            DispatchQueue.main.async {
                switch result {
                case .success(let representation): completion(representation, nil)
                case .failure(let error): completion(nil, error)
                }
            }
        }
    }

    private static func generate(_ request: Request) -> Result<QLThumbnailRepresentation, Error> {
        // The Shell parsing name requires Windows separators even though Foundation uses slashes.
        let path = request.fileURL.path.replacingOccurrences(of: "/", with: "\\")
        let width = request.size.width * request.scale
        let height = request.size.height * request.scale
        guard request.representationTypes.contains(.thumbnail),
              request.fileURL.isFileURL, !path.utf16.contains(0),
              request.scale > 0, width.isFinite, height.isFinite, width > 0, height > 0 else {
            return .failure(CocoaError(.fileReadInvalidFileName))
        }
        // Scale proportionally to the Shell thumbnail cache's 1024-pixel limit.
        let limit: CGFloat = 1024
        let ratio = min(1, limit / max(width, height))
        let pixelWidth = UInt32(min(limit, max(1, (width * ratio).rounded(.up))))
        let pixelHeight = UInt32(min(limit, max(1, (height * ratio).rounded(.up))))
        var bitmap = CraImagePixels()
        let status = craReadShellThumbnail(Array(path.utf16) + [0], pixelWidth, pixelHeight, &bitmap)
        guard status >= 0, let image = NSImage(bitmap: bitmap, sourceURL: request.fileURL) else {
            return .failure(NSError(domain: "Cra.WindowsShellThumbnail", code: Int(status)))
        }
        return .success(QLThumbnailRepresentation(image: image))
    }
}
