import Dispatch
import Foundation

public final class NSSharingService: NSObject {
    public struct Name: RawRepresentable, Equatable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(_ rawValue: String) { self.rawValue = rawValue }

        public static let composeEmail = Self("com.apple.share.Mail.compose")
        public static let composeMessage = Self("com.apple.share.Messages.compose")
        public static let sendViaAirDrop = Self("com.apple.share.AirDrop.send")
        public static let addToSafariReadingList = Self("com.apple.share.System.add-to-safari-reading-list")
        public static let addToIPhoto = Self("com.apple.share.System.add-to-iphoto")
        public static let addToAperture = Self("com.apple.share.System.add-to-aperture")
        public static let useAsTwitterProfileImage = Self("com.apple.share.Twitter.set-profile-image")
        public static let useAsDesktopPicture = Self("com.apple.share.System.set-desktop-image")
        public static let postImageOnFlickr = Self("com.apple.share.Flickr.post")
        public static let postVideoOnVimeo = Self("com.apple.share.Vimeo.post")
        public static let postVideoOnYouku = Self("com.apple.share.Youku.post")
        public static let postVideoOnTudou = Self("com.apple.share.Tudou.post")
        public static let cloudSharing = Self("com.apple.share.CloudSharing")
    }

    public let title: String
    public var menuItemTitle: String
    public let image: NSImage
    public let alternateImage: NSImage?
    public var subject: String?
    public var recipients: [String]?

    public init?(named serviceName: Name) {
        return nil
    }

    public init(title: String, image: NSImage, alternateImage: NSImage?, handler: @escaping () -> Void) {
        self.title = title
        self.menuItemTitle = title
        self.image = image
        self.alternateImage = alternateImage
        super.init()
    }

    public static func sharingServices(forItems items: [Any]) -> [NSSharingService] { [] }

    public func canPerform(withItems items: [Any]?) -> Bool { false }

    public func perform(withItems items: [Any]) {}
}

@preconcurrency @MainActor
public protocol NSSharingServicePickerDelegate: AnyObject {
    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker,
                              sharingServicesForItems items: [Any],
                              proposedSharingServices proposedServices: [NSSharingService]) -> [NSSharingService]
    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker,
                              didChoose service: NSSharingService?)
}

public extension NSSharingServicePickerDelegate {
    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker,
                              sharingServicesForItems items: [Any],
                              proposedSharingServices proposedServices: [NSSharingService]) -> [NSSharingService] {
        proposedServices
    }

    func sharingServicePicker(_ sharingServicePicker: NSSharingServicePicker,
                              didChoose service: NSSharingService?) {}
}

@preconcurrency @MainActor
public final class NSSharingServicePicker: NSObject {
    public weak var delegate: (any NSSharingServicePickerDelegate)?
    private let items: [Any]

    public init(items: [Any]) {
        self.items = items
        super.init()
    }

    public var standardShareMenuItem: NSMenuItem {
        let item = NSMenuItem(title: "Share", action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    public func show(relativeTo rect: NSRect, of view: NSView, preferredEdge: NSRectEdge) {
        _ = delegate?.sharingServicePicker(self, sharingServicesForItems: items, proposedSharingServices: [])
        DispatchQueue.main.async { [self] in
            MainActor.assumeIsolated {
                delegate?.sharingServicePicker(self, didChoose: nil)
            }
        }
    }
}
