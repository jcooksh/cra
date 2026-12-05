// Compile with NativeViewportLayout.swift and -D CRA_TEST_NATIVE_VIEWPORT_LAYOUT.
import Foundation
#if os(macOS)
import CoreGraphics
#endif

let pane = NativeViewportBounds(rect: CGRect(x: 40, y: 30, width: 100, height: 60),
                                windowHeight: 200, scale: 1.5)!
precondition(pane.x == 60 && pane.y == 165 && pane.width == 150 && pane.height == 90)

let fractional = NativeViewportBounds(rect: CGRect(x: -1.2, y: 2.2, width: 4, height: 3),
                                      windowHeight: 10, scale: 1.25)!
precondition(fractional.x == -2 && fractional.y == 6 && fractional.width == 6 && fractional.height == 4)
precondition(NativeViewportBounds(rect: .zero, windowHeight: 200, scale: 1) == nil)
precondition(NativeViewportBounds(rect: .infinite, windowHeight: 200, scale: 1) == nil)
precondition(NativeViewportBounds(rect: CGRect(x: 0, y: 0, width: 1, height: 1), windowHeight: 200, scale: 0) == nil)

let root = URL(fileURLWithPath: "/profiles/Chromium", isDirectory: true).standardizedFileURL
precondition(NativeProfileFolder.leaf(for: "/profiles/Chromium/Profile 2", under: root) == "Profile 2")
precondition(NativeProfileFolder.leaf(for: "/profiles/Other/Profile 2", under: root) == nil)
precondition(NativeProfileFolder.leaf(for: "/profiles/Chromium/Profile 2/Cache", under: root) == nil)
precondition(NativeProfileFolder.leaf(for: "/profiles/Chromium/../Profile 2", under: root) == nil)
print("PASS native viewport layout and profile selection")
