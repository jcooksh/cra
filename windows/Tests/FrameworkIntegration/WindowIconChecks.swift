import AppKit
import Foundation
import FrameworkTestSupport

@MainActor
func checkWindowIcons(in first: PlatformWindow, icons: URL) throws -> [(Bool, String)] {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let defaultsName = "Cra.WindowIconChecks.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: defaultsName), let firstHandle = first.handle else {
        return [(false, "open an isolated preference suite and find the first HWND")]
    }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let previousImage = NSApp.applicationIconImage
    defer {
        NSApp.applicationIconImage = previousImage
        defaults.removePersistentDomain(forName: defaultsName)
        try? FileManager.default.removeItem(at: folder)
    }
    let customURL = folder.appendingPathComponent("AppIcon.png")
    let manager = AppIconManager(defaults: defaults, customURL: customURL)
    manager.applyAtLaunch()
    let segmentsPixels = testIconPixels(testWindowIcon(firstHandle, 0))
    let segmentsSmallPixels = testIconPixels(testWindowIcon(firstHandle, 1))

    manager.select("original")
    let presetHandle = testWindowIcon(firstHandle, 0)
    let presetPixels = testIconPixels(presetHandle)
    let presetSmallHandle = testWindowIcon(firstHandle, 1)
    let presetSmallPixels = testIconPixels(presetSmallHandle)
    let restoredPreset = AppIconManager(defaults: defaults, customURL: customURL).selectedID
    let second = PlatformWindow(window: NSWindow())
    guard second.open(title: "Cra window icon inheritance check"), let secondHandle = second.handle else {
        return [(false, "create an HWND after selecting its application icon")]
    }
    defer { second.close() }
    second.window.orderOut(nil)
    first.window.makeKeyAndOrderFront(nil)
    let inherited = testWindowIcon(secondHandle, 0) == presetHandle && testWindowIcon(secondHandle, 1) == presetSmallHandle

    try manager.setCustom(from: icons.appendingPathComponent("candy.png"))
    let customHandle = testWindowIcon(firstHandle, 0)
    let customSmallHandle = testWindowIcon(firstHandle, 1)
    let customPixels = testIconPixels(customHandle)
    let customSmallPixels = testIconPixels(customSmallHandle)
    let bothChanged = testWindowIcon(secondHandle, 0) == customHandle && testWindowIcon(secondHandle, 1) == customSmallHandle
    let presetWasReleased = testIconPixels(presetHandle) == 0 && testIconPixels(presetSmallHandle) == 0
    let persisted = AppIconManager(defaults: defaults, customURL: customURL)
    persisted.applyAtLaunch()
    let loadedCustom = persisted.selectedID == AppIconManager.customID && persisted.customImage?.size == NSSize(width: 512, height: 512) &&
        testIconPixels(testWindowIcon(firstHandle, 0)) == customPixels
    let lookupBeforeRemoval = testWindowIcon(firstHandle, 0)
    persisted.removeCustom()
    let removed = persisted.selectedID == AppIconManager.defaultID && !FileManager.default.fileExists(atPath: customURL.path) &&
        testIconPixels(testWindowIcon(firstHandle, 0)) == segmentsPixels && testIconPixels(testWindowIcon(secondHandle, 1)) == segmentsSmallPixels &&
        testIconPixels(lookupBeforeRemoval) == 0

    return [
        (segmentsPixels != 0 && segmentsSmallPixels != 0, "launch selection installs real large and small Windows icons"),
        (restoredPreset == "original" && presetPixels != 0 && presetPixels != segmentsPixels &&
            presetSmallPixels != 0 && presetSmallPixels != segmentsSmallPixels, "original preset selection persists and changes both visible HWND icon sizes"),
        (inherited, "a newly created HWND inherits the selected preset"),
        (bothChanged && customPixels != 0 && customPixels != presetPixels && customSmallPixels != 0 && customSmallPixels != presetSmallPixels,
         "the original custom PNG path updates both established HWNDs"),
        (presetWasReleased, "replacing an icon releases both previous HICONs"),
        (loadedCustom, "a new manager reloads and applies the saved custom PNG"),
        (removed, "removing the custom PNG restores Segments to both HWNDs"),
        (testWindowIsVisibleOnPrimary(firstHandle) != 0 && testIsForeground(firstHandle) != 0,
         "the original HWND is still maximized and foreground on the primary display"),
    ]
}
