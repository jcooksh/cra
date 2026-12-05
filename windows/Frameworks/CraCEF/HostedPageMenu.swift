#if os(Windows)
import WinSDK

public enum CraChromiumString: Int32 {
    case openLinkInNewTab, searchLensForImage, searchWebForImage
}

extension CraCEFRuntime {
    private typealias TextReply = @convention(c) (UnsafeMutableRawPointer?, UnsafePointer<CChar>?) -> Void
    private typealias VisitString = @convention(c) (Int32, UnsafeMutableRawPointer?, TextReply) -> Void
    private typealias ImageTitle = @convention(c) (UnsafePointer<CChar>?, UnsafeMutableRawPointer?, TextReply) -> Void
    private typealias Configure = @convention(c) (UnsafePointer<CChar>, Int32, ImageTitle?) -> Void

    private static var linkTitle = "Open Link in New Tab"
    private static var linksOpenInBackground = true
    private static var imageTitle: ((String) -> String?)?

    public static func chromiumString(_ string: CraChromiumString) -> String? {
        guard !NativeHostedPages.stopping, let module = NativeHostedPages.api?.module,
              let address = GetProcAddress(module, "CraVisitHostedPageMenuString") else { return nil }
        var result: String?
        withUnsafeMutablePointer(to: &result) { output in
            unsafeBitCast(address, to: VisitString.self)(string.rawValue, output) { context, text in
                guard let context, let text else { return }
                context.assumingMemoryBound(to: String?.self).pointee = String(validatingCString: text)
            }
        }
        return result
    }

    public static func setLinkMenuTitle(_ title: String, opensInBackground: Bool) {
        guard !title.utf8.contains(0) else { return }
        linkTitle = title
        linksOpenInBackground = opensInBackground
        applyHostedPageMenu()
    }

    public static func setImageSearchTitle(_ handler: ((String) -> String?)?) {
        imageTitle = handler
        applyHostedPageMenu()
    }

    static func applyHostedPageMenu() {
        guard let module = NativeHostedPages.api?.module,
              let address = GetProcAddress(module, "CraConfigureHostedPageMenu") else { return }
        let callback: ImageTitle? = imageTitle == nil || NativeHostedPages.stopping ? nil : resolveImageTitle
        unsafeBitCast(address, to: Configure.self)(linkTitle, linksOpenInBackground ? 1 : 0, callback)
    }

    private static let resolveImageTitle: ImageTitle = { lens, context, reply in
        MainActor.assumeIsolated {
            guard let lens, let label = String(validatingCString: lens),
                  let result = imageTitle?(label), !result.utf8.contains(0) else { return }
            result.withCString { reply(context, $0) }
        }
    }
}
#endif
