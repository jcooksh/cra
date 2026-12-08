import Foundation
import WinSDK
@_exported import typealias CoreFoundation.CFURL

public typealias SystemSoundID = UInt32
public let noErr: Int32 = 0

private let captureSound: SystemSoundID = 1
private let unsupportedSound: Int32 = -50
private let captureResource = "/System/Library/Components/CoreAudio.component/Contents/SharedSupport/SystemSounds/system/Screen Capture.aif"

public func AudioServicesCreateSystemSoundID(_ url: CFURL, _ id: UnsafeMutablePointer<SystemSoundID>) -> Int32 {
    guard url.isFileURL, url.path.replacingOccurrences(of: "\\", with: "/") == captureResource else {
        return unsupportedSound
    }
    id.pointee = captureSound
    return noErr
}

public func AudioServicesPlaySystemSound(_ id: SystemSoundID) {
    guard id == captureSound else { return }
    // Honor the current user's configured notification sound without blocking capture.
    "SystemNotification".withCString(encodedAs: UTF16.self) { name in
        _ = PlaySoundW(name, nil, DWORD(SND_ALIAS | SND_ASYNC | SND_NODEFAULT))
    }
}
