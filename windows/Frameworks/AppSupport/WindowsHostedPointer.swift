#if os(Windows)
import AppKit
import CraCEF
import CraWindowsBrowserEntry
import Foundation
import WinSDK

@MainActor
enum WindowsHostedPointer {
    static func install() {
        guard let module = CraWindowsBrowserHost.chromeModule,
              let address = GetProcAddress(module, "CraConfigureHostedPointer") else {
            return CraLog.note("page pointer: missing Windows viewport hook")
        }
        let configure = unsafeBitCast(address, to: CraConfigureHostedPointerFn.self)
        guard configure({ window, type, x, y, flags, eventAge, number in
            guard let window, let type, let x, let y, let flags else { return 1 }
            return MainActor.assumeIsolated {
                let doubleClick = type.pointee == 3
                guard let kind = NSEvent.EventType(rawValue: UInt64(doubleClick ? 1 : type.pointee)) else { return 1 }
                var modifiers: NSEvent.ModifierFlags = []
                if flags.pointee & UInt32(MK_SHIFT) != 0 { modifiers.insert(.shift) }
                if flags.pointee & UInt32(MK_CONTROL) != 0 { modifiers.insert(.command) }
                if flags.pointee & 0x10000 != 0 { modifiers.insert(.option) }
                guard let event = NSEvent.mouseEvent(with: kind, location: NSPoint(x: x.pointee, y: y.pointee),
                                                       modifierFlags: modifiers, timestamp: max(0, ProcessInfo.processInfo.systemUptime - eventAge),
                                                       windowNumber: Int(bitPattern: window), context: nil,
                                                       eventNumber: Int(number), clickCount: doubleClick ? 2 : 1,
                                                       pressure: (kind == .leftMouseDown || kind == .leftMouseDragged) ? 1 : 0) else { return 1 }
                guard let next = NSEvent.filterHostedMouseEvent(event), next.window === event.window else { return 0 }
                if next !== event {
                    switch next.type {
                    case .leftMouseDown: type.pointee = next.clickCount == 2 ? 3 : 1
                    case .leftMouseUp, .mouseMoved, .leftMouseDragged: type.pointee = Int32(next.type.rawValue)
                    default: return 0
                    }
                    x.pointee = next.locationInWindow.x
                    y.pointee = next.locationInWindow.y
                    flags.pointee = (next.modifierFlags.contains(.shift) ? UInt32(MK_SHIFT) : 0)
                        | (next.modifierFlags.contains(.command) ? UInt32(MK_CONTROL) : 0)
                }
                return 1
            }
        }) != 0 else { return CraLog.note("page pointer: could not register Windows viewport hook") }
        CraWindowsBrowserHost.whenStopping { _ = configure(nil) }
    }

    static func installZoomShortcuts() {
        typealias ZoomKey = @convention(c) (UnsafeMutableRawPointer?, UInt32, Int32, Int32) -> Int32
        typealias ConfigureZoomKeys = @convention(c) (ZoomKey?) -> Int32
        guard let module = CraWindowsBrowserHost.chromeModule,
              let address = GetProcAddress(module, "CraConfigureHostedZoomKeys") else { return }
        let configure = unsafeBitCast(address, to: ConfigureZoomKeys.self)
        guard configure({ owner, key, shifted, repeating in
            guard let owner else { return 0 }
            return MainActor.assumeIsolated {
                let character: String
                let keyCode: UInt16
                switch Int32(key) {
                case VK_OEM_PLUS: (character, keyCode) = ("=", 24)
                case VK_ADD: (character, keyCode) = ("=", 69)
                case VK_OEM_MINUS: (character, keyCode) = ("-", 27)
                case VK_SUBTRACT: (character, keyCode) = ("-", 78)
                case 0x30: (character, keyCode) = ("0", 29)
                case VK_NUMPAD0: (character, keyCode) = ("0", 82)
                default: return 0
                }
                let app = NSApplication.shared
                guard let window = app.window(withWindowNumber: Int(bitPattern: owner)),
                      window === app.keyWindow,
                      let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
                                                  modifierFlags: shifted != 0 ? [.command, .shift] : [.command],
                                                  timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: window.windowNumber, context: nil,
                                                  characters: character, charactersIgnoringModifiers: character,
                                                  isARepeat: repeating != 0, keyCode: keyCode) else { return 0 }
                return app.performHostedKeyEquivalent(event) ? 1 : 0
            }
        }) != 0 else { return }
        CraWindowsBrowserHost.whenStopping { _ = configure(nil) }
    }
}
#endif
