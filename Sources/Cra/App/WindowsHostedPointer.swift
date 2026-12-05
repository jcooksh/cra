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
}
#endif
