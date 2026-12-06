@_exported import CarbonWindowsNative
@_exported import Foundation

public typealias CFString = NSString
public typealias CFData = NSData
public let noErr: OSStatus = 0

public let kTISPropertyInputSourceID = "InputSourceID"
public let kTISPropertyUnicodeKeyLayoutData = "UnicodeKeyLayoutData"
public let kTISNotifySelectedKeyboardInputSourceChanged = "com.apple.HIToolbox.selectedKeyboardInputSourceChanged"

/// Windows uses an HKL instead of an Apple layout table. Preserve the native
/// input-source identity and store its handle in the compatibility layout data.
public struct UCKeyboardLayout {
    let handle: UInt
}

public final class TISInputSource {
    let id: NSString
    let data: NSData

    init(handle: UInt) {
        id = "win32:\(String(handle, radix: 16))" as NSString
        var layout = UCKeyboardLayout(handle: handle)
        data = NSData(bytes: &layout, length: MemoryLayout<UCKeyboardLayout>.size)
    }
}

public func TISCopyCurrentKeyboardLayoutInputSource() -> Unmanaged<TISInputSource>? {
    let layout = craCarbonCurrentLayout()
    guard layout != 0 else { return nil }
    return .passRetained(TISInputSource(handle: layout))
}

public func TISGetInputSourceProperty(_ source: TISInputSource, _ name: String) -> UnsafeRawPointer? {
    switch name {
    case kTISPropertyInputSourceID: UnsafeRawPointer(Unmanaged.passUnretained(source.id).toOpaque())
    case kTISPropertyUnicodeKeyLayoutData: UnsafeRawPointer(Unmanaged.passUnretained(source.data).toOpaque())
    default: nil
    }
}

public func LMGetKbdType() -> UInt8 { 0 }

/// Windows has no system-wide HIToolbox secure event input mode.
public func IsSecureEventInputEnabled() -> Bool { false }

public func UCKeyTranslate(_ layout: UnsafePointer<UCKeyboardLayout>, _ code: UInt16, _ action: UInt16,
                           _ modifiers: UInt32, _ keyboardType: UInt32, _ options: OptionBits,
                           _ dead: UnsafeMutablePointer<UInt32>, _ capacity: Int,
                           _ length: UnsafeMutablePointer<Int>, _ buffer: UnsafeMutablePointer<UniChar>) -> OSStatus {
    let handle = UnsafeRawPointer(layout).loadUnaligned(as: UInt.self)
    let count = craCarbonTranslate(handle, code, modifiers, buffer, Int32(clamping: capacity))
    length.pointee = Int(count)
    dead.pointee = 0
    return noErr
}

public enum DistributedNotificationCenter {
    @MainActor
    public static func `default`() -> NotificationCenter {
        craCarbonWatchLayout {
            NotificationCenter.default.post(name: .init(kTISNotifySelectedKeyboardInputSourceChanged), object: nil)
        }
        return .default
    }
}
