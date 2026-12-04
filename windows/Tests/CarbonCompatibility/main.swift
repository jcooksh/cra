import Carbon
import CarbonProbeSupport
import Foundation

// The rest of KeyBindings.swift and the application's logging backend are outside this hardware fixture.
typealias Shortcut = KeyChord
enum CraLog { static func note(_ message: String) { print(message) } }

@main
private enum CarbonCompatibilityChecks {
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        let injected = args.contains("--windows-input")
        let destination = args.firstIndex(of: "--result").flatMap { index in
            args.indices.contains(index + 1) ? URL(fileURLWithPath: args[index + 1]) : nil
        }
        var lines: [String] = []
        func note(_ message: String) {
            lines.append(message)
            print(message)
            if let destination { try? (lines.joined(separator: "\n") + "\n").write(to: destination, atomically: true, encoding: .utf8) }
        }
        func require(_ passes: Bool, _ message: String) {
            note((passes ? "PASS " : "FAIL ") + message)
            if !passes { craCarbonProbeClose(); exit(1) }
        }
        func display(_ message: String) {
            (Array(message.utf16) + [0]).withUnsafeBufferPointer { craCarbonProbeTitle($0.baseAddress) }
        }

        require(craCarbonProbeOpen() != 0, "native Win32 keyboard window opened")
        for _ in 0..<60 where craCarbonProbeReady() == 0 { _ = craCarbonProbePump(100) }
        require(craCarbonProbeReady() != 0, "keyboard window is maximized and foreground on the primary monitor")
        require(craCarbonCurrentLayout() != 0 && KeyboardLayoutCharacters.types(" "),
                "original keyboard layout service reads the active Windows layout through ToUnicodeEx")
        let typedSpace = KeyChord(key: " ", modifiers: KeyChord.Modifiers.command.rawValue)
        require(GlobalHotkey.keyCode(for: typedSpace) == 49, "original global lookup resolves the physical space key")
        let chord = KeyChord(key: "\u{F70C}", modifiers: KeyChord.Modifiers.command.rawValue | KeyChord.Modifiers.option.rawValue)
        require(GlobalHotkey.keyCode(for: chord) == UInt32(kVK_F9), "original global lookup maps F9")
        var fired = 0
        let hotkey = GlobalHotkey { fired += 1 }
        hotkey.set(chord)
        display(injected ? "Delivering Ctrl+Alt+F9 through the Windows input queue..." : "Press Ctrl+Alt+F9 on the Windows keyboard.")
        if injected { require(craCarbonProbeSendKeys() != 0, "Windows accepted the scoped probe input") }
        for _ in 0..<200 where fired == 0 && craCarbonProbeReady() != 0 { _ = craCarbonProbePump(100) }
        require(fired == 1 && craCarbonProbeReady() != 0, "original global shortcut callback received one WM_HOTKEY")
        hotkey.set(nil)
        var reserved: EventHotKeyRef?
        let event = EventHotKeyID(signature: 0x43524254, id: 7)
        let status = RegisterEventHotKey(UInt32(kVK_F9), GlobalShortcut.carbonModifiers(chord.keys), event,
                                         GetApplicationEventTarget(), 0, &reserved)
        require(status == OSStatus(noErr) && reserved != nil, "original cleanup freed the Windows shortcut for registration")
        if let reserved { _ = UnregisterEventHotKey(reserved) }
        display("Original keyboard lookup, native shortcut delivery and cleanup passed.")
        note("PASS framework integration finished")
        for _ in 0..<30 { _ = craCarbonProbePump(100) }
        craCarbonProbeClose()
    }
}
