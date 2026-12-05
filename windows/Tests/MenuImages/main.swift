import AppKit
import Foundation
import FrameworkTestSupport
import MenuInteractionSupport
import WinSDK

@MainActor
private final class PinTarget {
    var clicked: NSMenuItem?
}

@MainActor
private func run(result: URL?) -> Bool {
    func icon(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 32, height: 32), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setFillColor(color.withAlphaComponent(0.7).cgColor)
            context.fill(rect.insetBy(dx: 6, dy: 6))
            return true
        }
    }

    let red = icon(NSColor(red: 1, green: 0, blue: 0, alpha: 1))
    let green = icon(NSColor(red: 0, green: 0.85, blue: 0, alpha: 1))
    let target = PinTarget()
    let action = Selector(PinTarget.self, sender: NSMenuItem.self) { $0.clicked = $1 }
    let pinned = ExtensionMenuIcon.pinItem(name: "Reader", icon: red, isPinned: true, action: action)
    pinned.target = target
    let unavailable = ExtensionMenuIcon.pinItem(name: "Unavailable reader", icon: red, isPinned: false, action: action)
    unavailable.isEnabled = false
    let fallback = ExtensionMenuIcon.pinItem(name: "Other extension", icon: nil, isPinned: false, action: action)
    let menu = NSMenu(title: "Pin Extensions")
    menu.autoenablesItems = false
    menu.addItem(pinned)
    menu.addItem(unavailable)
    menu.addItem(fallback)

    let window = NSWindow(contentRect: .zero, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
    let content = NSView(frame: .zero)
    let anchor = NSView(frame: NSRect(x: 160, y: 120, width: 80, height: 60))
    window.contentView = content
    content.addSubview(anchor)
    let native = PlatformWindow(window: window)
    var passed = false
    let started = ProcessInfo.processInfo.systemUptime

    func finish(_ text: String) {
        print(text)
        do {
            if let result { try (text + "\n").write(to: result, atomically: true, encoding: .utf8) }
        } catch { passed = false }
        native.close()
    }

    native.didResize = { size in anchor.frame.origin.y = size.height - 140 }
    native.didTick = {
        guard let handle = native.handle else { return }
        guard testIsForeground(handle) != 0, testWindowIsVisibleOnPrimary(handle) != 0 else {
            if ProcessInfo.processInfo.systemUptime - started > 12 {
                finish("FAIL popup owner must be maximized on the foreground primary display")
            }
            return
        }
        native.setTimer(milliseconds: 0)
        let location = NSPoint(x: 20, y: 40)
        let point = anchor.convert(location, to: nil)
        let x = Int32((point.x * native.scale).rounded())
        let y = Int32(((native.size.height - point.y) * native.scale).rounded())

        guard red.size == NSSize(width: 32, height: 32), pinned.image?.size == NSSize(width: 16, height: 16),
              pinned.image !== red, fallback.image != nil else {
            finish("FAIL original pin row artwork and independent NSImage copy sizing")
            return
        }
        @MainActor func probe(row: Int32) -> (Bool, TestMenuReceipt)? {
            guard testMenuBegin(handle, row, -1, x, y) != 0 else { return nil }
            let selected = menu.popUp(positioning: nil, at: location, in: anchor)
            return (selected, testMenuEnd(handle))
        }

        guard let (selected, first) = probe(row: 0) else {
            finish("FAIL opening native Pin Extensions menu")
            return
        }
        guard selected, target.clicked === pinned, first.visible != 0,
              first.images == 7, first.releasedImages == 7, first.checkedRows == 1, first.disabledRows == 2,
              first.imageDpi > 0, first.imageSize == (first.imageDpi + 5) / 6,
              first.transparentPixels > 0, first.translucentPixels > 0, first.colorPixels > 0,
              first.disabledGray == 1, first.bitmapColorBalance > 0, first.displayedRedPixels > 0 else {
            finish("FAIL displayed checked and disabled extension images or DPI/alpha/ownership: \(first)")
            return
        }
        pinned.image = ExtensionMenuIcon.image(green)
        menu.removeItem(fallback)
        guard let (reopened, second) = probe(row: -1) else {
            finish("FAIL reopening popup after replacing artwork and removing a row")
            return
        }
        guard !reopened, second.images == 3, second.releasedImages == 3,
              second.bitmapColorBalance < 0,
              second.displayedGreenPixels > first.displayedGreenPixels,
              second.displayedRedPixels < first.displayedRedPixels else {
            finish("FAIL replacing artwork and removing row before reopening: \(second)")
            return
        }
        pinned.image = nil
        guard let (cleared, third) = probe(row: -1), !cleared, third.images == 2, third.releasedImages == 2,
              third.checkedRows == 1 else {
            finish("FAIL clearing image while preserving checkmark on reopen")
            return
        }
        // Exercise the same submenu through the normal attached app menu and its refresh path.
        let bar = NSMenu()
        let branch = NSMenuItem(title: "Pin Extensions", action: nil, keyEquivalent: "")
        branch.submenu = menu
        bar.addItem(branch)
        let owner = handle.assumingMemoryBound(to: HWND__.self)
        pinned.image = ExtensionMenuIcon.image(red)
        let folder = NSMenuItem(title: "Design & Research", action: nil, keyEquivalent: "")
        let nested = NSMenuItem(title: folder.title, action: nil, keyEquivalent: "")
        menu.addItem(folder)
        menu.addItem(nested)
        nested.indentationLevel = 16
        guard nested.indentationLevel == 15, menu.index(of: nested) == menu.numberOfItems - 1,
              menu.index(of: folder) == menu.numberOfItems - 2, bar.index(of: nested) == -1 else {
            finish("FAIL looking up identically named folder rows by identity and bounding indentation")
            return
        }
        nested.indentationLevel = 2
        NSApplication.shared.mainMenu = bar
        func bitmap(_ submenu: HMENU, at index: UINT) -> HBITMAP? {
            var info = MENUITEMINFOW()
            info.cbSize = UINT(MemoryLayout<MENUITEMINFOW>.size)
            info.fMask = UINT(MIIM_BITMAP)
            return GetMenuItemInfoW(submenu, index, true, &info) ? info.hbmpItem : nil
        }
        func isLive(_ handle: HBITMAP) -> Bool {
            var info = BITMAP()
            return GetObjectW(handle, Int32(MemoryLayout<BITMAP>.size), &info) != 0
        }
        guard let menuBar = GetMenu(owner), let submenu = GetSubMenu(menuBar, 0),
              let oldBitmap = bitmap(submenu, at: 0), isLive(oldBitmap) else {
            finish("FAIL attaching app menu artwork to an owned HWND")
            return
        }
        var label = [WCHAR](repeating: 0, count: 128)
        let copied = GetMenuStringW(submenu, UINT(menu.index(of: nested)), &label, Int32(label.count), UINT(MF_BYPOSITION))
        guard copied > 0, String(decoding: label.prefix(Int(copied)), as: UTF16.self) == "\u{2003}\u{2003}Design && Research" else {
            finish("FAIL drawing the nested folder's depth in the attached native menu")
            return
        }
        menu.removeItem(folder)
        guard menu.index(of: folder) == -1, menu.index(of: nested) == menu.numberOfItems - 1 else {
            finish("FAIL updating folder row indices after removal")
            return
        }
        pinned.image = nil
        _ = SendMessageW(owner, UINT(WM_INITMENUPOPUP), WPARAM(UInt(bitPattern: submenu)), 0)
        _ = GdiFlush()
        let refreshed = bitmap(submenu, at: 0)
        let oldRemains = isLive(oldBitmap)
        guard refreshed == nil, !oldRemains,
              let survivingBitmap = bitmap(submenu, at: 1) else {
            finish("FAIL app menu refresh releases replaced artwork, image \(String(describing: refreshed)), old alive \(oldRemains)")
            return
        }
        NSApplication.shared.mainMenu = nil
        _ = GdiFlush()
        guard GetMenu(owner) == nil, !isLive(survivingBitmap) else {
            finish("FAIL app menu detachment releases artwork")
            return
        }
        passed = true
        finish("PASS original Pin Extensions row, visible red/green pixels \(first.displayedRedPixels)/\(second.displayedGreenPixels), transparent/translucent alpha and disabled grayscale\n"
               + "PASS \(first.imageSize) px at \(first.imageDpi) DPI, checkmark and action, replace/remove/clear and GDI object release\nPASS attached app menu refresh and detachment release GDI images\nPASS framework integration finished")
    }
    guard native.open(title: "Cra Pin Extensions menu", maximized: true) else { return false }
    native.setTimer(milliseconds: 250)
    return PlatformWindow.run() == 0 && passed
}

let args = CommandLine.arguments
let result = args.firstIndex(of: "--result").flatMap { index in
    args.indices.contains(index + 1) ? URL(fileURLWithPath: args[index + 1]) : nil
}
exit(MainActor.assumeIsolated { run(result: result) } ? 0 : 1)
