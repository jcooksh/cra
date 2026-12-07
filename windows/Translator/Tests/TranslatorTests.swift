import Foundation
import XCTest

final class TranslatorTests: XCTestCase {
    private var executableURL: URL {
        // Locate `translate-button-actions` next to the test bundle in the SwiftPM products directory.
        let bundleURL = Bundle(for: Self.self).bundleURL
        let binDir = bundleURL.deletingLastPathComponent()
        let direct = binDir.appendingPathComponent("translate-button-actions")
        if FileManager.default.isExecutableFile(atPath: direct.path) { return direct }
        return binDir.appendingPathComponent("translate-button-actions.exe")
    }

    private func runTranslator(mode: String? = "--prepare-application",
                               fileName: String,
                               source: String) throws -> (status: Int32, stdout: String, stderr: String, output: String?) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("translator-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let input = dir.appendingPathComponent(fileName)
        let output = dir.appendingPathComponent("Generated_\(fileName)")
        try source.write(to: input, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = executableURL
        process.arguments = (mode.map { [$0] } ?? []) + [input.path, output.path]
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        try process.run()
        process.waitUntilExit()

        let stdout = String(decoding: outPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let stderr = String(decoding: errPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        let generated = try? String(contentsOf: output, encoding: .utf8)
        return (process.terminationStatus, stdout, stderr, generated)
    }

    func testInstallsWindowsStartupTabFilterWithoutChangingSharedWelcomePolicy() throws {
        let source = """
        let dropsStartUpPage = { [weak self] (url: String) -> Bool in
            guard let self, Date().timeIntervalSince(launchedAt) < 10,
                  !hasNewExtension || self.store.allTabs().contains(where: { $0.tab?.url == url }) else { return false }
            return true
        }
        PageWindowStart.install()
        let otherStartupCheck = Date().timeIntervalSince(launchedAt) < 10
        """
        let result = try runTranslator(fileName: "AppDelegate.swift", source: source)
        XCTAssertEqual(result.status, 0, result.stderr)
        let out = try XCTUnwrap(result.output)
        XCTAssertTrue(out.contains("CraCEFRuntime.setStartupTabFilter"))
        XCTAssertTrue(out.contains("CraCEFRuntime.startupPageIdentity(raw) == target"))
        XCTAssertTrue(out.contains("self.store.profileDirectoryName(space: space) == folder"))
        XCTAssertTrue(out.contains("guard let self, Date().timeIntervalSince(launchedAt) < 10,"))
        XCTAssertEqual(out.components(separatedBy: "PageWindowStart.install()").count, 2)
        XCTAssertTrue(out.contains("let otherStartupCheck = Date().timeIntervalSince(launchedAt) < 10"))
    }

    func testStripsObjCAndObjectSpecifierOverride() throws {
        let source = """
        import AppKit
        @MainActor
        @objc(AppleScriptWindowWrapper)
        @objcMembers
        final class Wrapper: NSObject {
            @objc var id: String { "" }
            @objc(_opaqueRectForWindowMoveWhenInTitlebar)
            func dragExclusion() -> NSRect { .zero }
            override var objectSpecifier: NSScriptObjectSpecifier? { nil }
        }
        #if os(macOS)
        @objc final class MacOnly: NSObject {}
        #endif
        """
        let result = try runTranslator(fileName: "AppleScripting.swift", source: source)
        XCTAssertEqual(result.status, 0, result.stderr)
        let out = try XCTUnwrap(result.output)
        XCTAssertFalse(out.contains("@objc(AppleScriptWindowWrapper)"))
        XCTAssertFalse(out.contains("@objcMembers"))
        XCTAssertFalse(out.contains("@objc var id"))
        XCTAssertFalse(out.contains("@objc(_opaqueRectForWindowMoveWhenInTitlebar)"))
        XCTAssertFalse(out.contains("override var objectSpecifier"))
        XCTAssertTrue(out.contains("var objectSpecifier: NSScriptObjectSpecifier?"))
        // #if os(macOS) block must remain untouched.
        XCTAssertTrue(out.contains("@objc final class MacOnly"))
    }

    func testSymbolicSelectors() throws {
        let source = """
        import AppKit
        final class Demo: NSResponder {
            func check(_ item: NSMenuItem, page: CraBrowser?, sender: Any?) -> Bool {
                _ = CraCEFRuntime.responds(to: #selector(CraCEFRuntime.uninstallExtension(_:profilePath:)))
                _ = CraCEFRuntime.responds(to: #selector(CraCEFRuntime.debugFreeWhileDefaultZoneMoves))
                _ = page?.responds(to: #selector(CraBrowser.runExtensionCommand(_:extension:)))
                NSApp.sendAction(#selector(NSResponder.insertText(_:)), to: nil, from: "a")
                _ = nextResponder?.tryToPerform(#selector(cancelOperation(_:)), with: sender)
                switch item.action {
                case #selector(undo(_:)): return true
                case #selector(copy(_:)), #selector(cut(_:)), #selector(delete(_:)): return false
                default: return true
                }
            }
        }
        """
        let result = try runTranslator(fileName: "Demo.swift", source: source)
        XCTAssertEqual(result.status, 0, result.stderr)
        let out = try XCTUnwrap(result.output)
        XCTAssertFalse(out.contains("#selector"))
        XCTAssertTrue(out.contains(#"AppKit.Selector("uninstallExtension:profilePath:")"#))
        XCTAssertTrue(out.contains(#"AppKit.Selector("debugFreeWhileDefaultZoneMoves")"#))
        XCTAssertTrue(out.contains(#"AppKit.Selector("runExtensionCommand:extension:")"#))
        XCTAssertTrue(out.contains(#"AppKit.Selector("insertText:")"#))
        XCTAssertTrue(out.contains(#"AppKit.Selector("cancelOperation:")"#))
        XCTAssertTrue(out.contains(#"case AppKit.Selector("undo:"):"#))
        XCTAssertTrue(out.contains(#"case AppKit.Selector("copy:"), AppKit.Selector("cut:"), AppKit.Selector("delete:"):"#))
    }

    func testExtendedTargetActionAndDisplayLinkSelectors() throws {
        let source = """
        import AppKit
        import QuartzCore

        final class Spring {
            func fly(_ window: NSWindow) {
                let link = window.displayLink(target: self, selector: #selector(tick(_:)))
                link.add(to: .main, forMode: .common)
            }
            @objc private func tick(_ link: CADisplayLink) {}
        }

        struct MenuRepresentable {
            func make(_ button: NSPopUpButton, coordinator: Coordinator) {
                button.target = coordinator
                button.action = #selector(Coordinator.selectProvider(_:))
            }
            final class Coordinator: NSObject {
                @objc func selectProvider(_ sender: NSPopUpButton) {}
            }
        }

        enum MenuItems {
            private final class Action: NSObject {
                @objc func fire() {}
            }
            static func add() -> NSMenuItem {
                NSMenuItem(title: "Run", action: #selector(Action.fire), keyEquivalent: "")
            }
        }

        final class PanelHost: NSObject {
            func show(_ panel: NSColorPanel, _ view: NSView) {
                panel.setTarget(self)
                panel.setAction(#selector(changed(_:)))
                view.addGestureRecognizer(NSClickGestureRecognizer(target: self, action: #selector(clicked)))
                let pairs: [(String, Selector)] = [("A", #selector(clicked))]
                _ = pairs
                _ = NSMenuItem(title: "Take", action: #selector(TakeOver.take(_:)), keyEquivalent: ".")
            }
            @objc private func changed(_ panel: NSColorPanel) {}
            @objc private func clicked() {}
        }

        final class TakeOver: NSObject {
            @objc func take(_ sender: Any?) {}
        }

        extension AppDelegate {
            func diag(_ menu: NSMenu) {
                RunLoop.main.perform(#selector(self.dismissReportedMenu(_:)), target: self, argument: menu, order: 0, modes: [.default])
            }
            @objc private func dismissReportedMenu(_ menu: NSMenu) {}
        }
        """
        let result = try runTranslator(fileName: "Actions.swift", source: source)
        XCTAssertEqual(result.status, 0, result.stderr)
        let out = try XCTUnwrap(result.output)
        XCTAssertFalse(out.contains("#selector"))
        XCTAssertFalse(out.contains("@objc"))
        XCTAssertTrue(out.contains("AppKit.DisplayLinkSelector(Spring.self) { target, link in target.tick(link) }"))
        XCTAssertTrue(out.contains("AppKit.Selector(Coordinator.self, sender: NSPopUpButton.self) { target, sender in target.selectProvider(sender) }"))
        XCTAssertTrue(out.contains("AppKit.Selector(Action.self) { target in target.fire() }"))
        XCTAssertTrue(out.contains("AppKit.Selector(PanelHost.self, sender: NSColorPanel.self) { target, sender in target.changed(sender) }"))
        XCTAssertTrue(out.contains("AppKit.Selector(PanelHost.self) { target in target.clicked() }"))
        XCTAssertTrue(out.contains("AppKit.Selector(TakeOver.self) { target in target.take(nil) }"))
        XCTAssertTrue(out.contains("AppKit.Selector(AppDelegate.self, sender: NSMenu.self) { target, sender in MainActor.assumeIsolated { target.dismissReportedMenu(sender) } }"))
    }

    func testOptionalProtocolDelegateCallsAndNSColorConvenienceInit() throws {
        let source = """
        import AppKit
        func forward(_ window: NSWindow, _ menu: NSMenu) {
            window.delegate?.windowDidResignKey?(Notification(name: NSWindow.didResignKeyNotification, object: window))
            window.delegate?.windowDidBecomeKey?(Notification(name: NSWindow.didBecomeKeyNotification, object: window))
            window.delegate?.windowDidResize?(Notification(name: NSWindow.didResizeNotification, object: window))
            menu.delegate?.menuNeedsUpdate?(menu)
        }
        private extension NSColor {
            convenience init?(hexString: String) { self.init(white: 0, alpha: 1) }
        }
        final class RegularClass: NSObject {
            convenience init(value: Int) { self.init() }
        }
        """
        let result = try runTranslator(fileName: "Delegates.swift", source: source)
        XCTAssertEqual(result.status, 0, result.stderr)
        let out = try XCTUnwrap(result.output)
        XCTAssertTrue(out.contains("window.delegate?.windowDidResignKey(Notification("))
        XCTAssertTrue(out.contains("window.delegate?.windowDidBecomeKey(Notification("))
        XCTAssertTrue(out.contains("window.delegate?.windowDidResize(Notification("))
        XCTAssertTrue(out.contains("menu.delegate?.menuNeedsUpdate(menu)"))
        XCTAssertFalse(out.contains("convenience init?(hexString"))
        XCTAssertTrue(out.contains("init?(hexString: String)"))
        XCTAssertTrue(out.contains("convenience init(value: Int)"))
    }

    func testObjCRuntimeIntrospectionAndAnyObjectResponds() throws {
        let appLink = """
        import Foundation
        func check() -> Bool {
            (CraCEFRuntime.self as AnyObject).responds(to: NSSelectorFromString("appLinkInitiatingOrigin"))
        }
        """
        let r1 = try runTranslator(fileName: "AppLinkPrompt.swift", source: appLink)
        XCTAssertEqual(r1.status, 0, r1.stderr)
        XCTAssertTrue(try XCTUnwrap(r1.output).contains(#"CraCEFRuntime.responds(to: NSSelectorFromString("appLinkInitiatingOrigin"))"#))

        let probe = """
        import AppKit
        enum WindowColourProbe {
            private typealias CaptureFn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            private static let capture: CaptureFn? = {
                guard let cg = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
                      let fn = dlsym(cg, "CGWindowListCreateImage") else { return nil }
                return unsafeBitCast(fn, to: CaptureFn.self)
            }()
        }
        """
        let r2 = try runTranslator(fileName: "WindowColourProbe.swift", source: probe)
        XCTAssertEqual(r2.status, 0, r2.stderr)
        let probeOut = try XCTUnwrap(r2.output)
        XCTAssertFalse(probeOut.contains("@convention(c)"))
        XCTAssertTrue(probeOut.contains("private static let capture: CaptureFn? = nil"))

        let sidebar = """
        import AppKit
        final class Sidebar {
            var cornersReadout: String {
                guard let p = panel, let frameView = p.contentView?.superview else { return "no panel" }
                typealias RadiusIMP = @convention(c) (AnyObject, Selector) -> CGFloat
                let sel = NSSelectorFromString("_cornerRadius")
                let panelRadius = class_getInstanceMethod(type(of: frameView), sel).map {
                    unsafeBitCast(method_getImplementation($0), to: RadiusIMP.self)(frameView, sel)
                }
                return "\\(panelRadius ?? 0)"
            }
        }
        """
        let r3 = try runTranslator(fileName: "FloatingSidebar.swift", source: sidebar)
        XCTAssertEqual(r3.status, 0, r3.stderr)
        let sidebarOut = try XCTUnwrap(r3.output)
        XCTAssertFalse(sidebarOut.contains("@convention(c)"))
        XCTAssertFalse(sidebarOut.contains("class_getInstanceMethod"))
        XCTAssertTrue(sidebarOut.contains("let panelRadius: CGFloat? = nil"))

        let little = """
        import AppKit
        final class LittleWindow: NSPanel {
            func becomeActivating() {
                styleMask.remove(.nonactivatingPanel)
                let set = NSSelectorFromString("_setPreventsActivation:")
                guard responds(to: set) else { return }
                typealias Setter = @convention(c) (AnyObject, Selector, Bool) -> Void
                unsafeBitCast(method(for: set), to: Setter.self)(self, set, false)
            }
            var preventsActivation: Bool? {
                let get = NSSelectorFromString("_preventsActivation")
                guard responds(to: get) else { return nil }
                typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
                return unsafeBitCast(method(for: get), to: Getter.self)(self, get)
            }
            static func cornerRadius(of window: NSWindow) -> CGFloat {
                typealias RadiusIMP = @convention(c) (AnyObject, Selector) -> CGFloat
                let sel = NSSelectorFromString("_cornerRadius")
                guard let frameView = window.contentView?.superview, let method = class_getInstanceMethod(type(of: frameView), sel) else { return LittleMetrics.cornerRadius }
                let radius = unsafeBitCast(method_getImplementation(method), to: RadiusIMP.self)(frameView, sel)
                return radius > 0 ? radius : LittleMetrics.cornerRadius
            }
        }
        """
        let r4 = try runTranslator(fileName: "LittleWindowController.swift", source: little)
        XCTAssertEqual(r4.status, 0, r4.stderr)
        let littleOut = try XCTUnwrap(r4.output)
        XCTAssertFalse(littleOut.contains("@convention(c)"))
        XCTAssertFalse(littleOut.contains("class_getInstanceMethod"))
        XCTAssertFalse(littleOut.contains("method_getImplementation"))
        XCTAssertTrue(littleOut.contains("func becomeActivating() { styleMask.remove(.nonactivatingPanel) }"))
        XCTAssertTrue(littleOut.contains("var preventsActivation: Bool? { nil }"))
        XCTAssertTrue(littleOut.contains("static func cornerRadius(of window: NSWindow) -> CGFloat { LittleMetrics.cornerRadius }"))
    }

    func testWindowServerCGSPrivateAPIs() throws {
        let pip = """
        import AppKit
        @MainActor
        enum BackgroundCursor {
            private typealias MainConnection = @convention(c) () -> Int32
            private typealias SetProperty = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
            private static let calls: (MainConnection, SetProperty)? = {
                let any = UnsafeMutableRawPointer(bitPattern: -2)   // RTLD_DEFAULT
                guard let main = dlsym(any, "CGSMainConnectionID"), let set = dlsym(any, "CGSSetConnectionProperty") else { return nil }
                return (unsafeBitCast(main, to: MainConnection.self), unsafeBitCast(set, to: SetProperty.self))
            }()
            private static var isAllowed = false

            static func allow(_ on: Bool) {
                guard on != isAllowed, let calls else { return }
                isAllowed = on
                let cid = calls.0()
                _ = calls.1(cid, cid, "SetsCursorInBackground" as CFString, (on ? kCFBooleanTrue : kCFBooleanFalse) as CFTypeRef)
            }
        }
        """
        let pipResult = try runTranslator(fileName: "PictureInPictureChrome.swift", source: pip)
        XCTAssertEqual(pipResult.status, 0, pipResult.stderr)
        let pipOut = try XCTUnwrap(pipResult.output)
        XCTAssertFalse(pipOut.contains("@convention(c)"))
        XCTAssertFalse(pipOut.contains("CFString"))
        XCTAssertFalse(pipOut.contains("CFTypeRef"))
        XCTAssertFalse(pipOut.contains("kCFBooleanTrue"))
        XCTAssertFalse(pipOut.contains("dlsym"))
        XCTAssertTrue(pipOut.contains("@MainActor"))
        XCTAssertTrue(pipOut.contains("enum BackgroundCursor {"))
        XCTAssertTrue(pipOut.contains("private static var isAllowed = false"))
        XCTAssertTrue(pipOut.contains("static func allow(_ on: Bool) { guard on != isAllowed else { return }; isAllowed = on }"))
        // Exact line count preserved inside #sourceLocation wrapper (wrapper adds 2 lines: header + footer).
        let pipInputLines = pip.components(separatedBy: "\n").count
        let pipOutputLines = pipOut.components(separatedBy: "\n").count
        XCTAssertEqual(pipOutputLines - 3, pipInputLines)
        // Idempotent on second run.
        let pipSecond = try runTranslator(fileName: "PictureInPictureChrome.swift", source: pipOut)
        XCTAssertEqual(pipSecond.status, 0, pipSecond.stderr)
        XCTAssertNil(pipSecond.output)

        let spaces = """
        import AppKit

        @MainActor
        enum WindowSpaces {
            private typealias MainConnection = @convention(c) () -> Int32
            private typealias SpacesForWindows = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
            private typealias SpaceType = @convention(c) (Int32, UInt64) -> Int32
            private static func symbol<T>(_ name: String, as: T.Type) -> T? {
                dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: T.self) }   // RTLD_DEFAULT
            }
            private static let connection = symbol("CGSMainConnectionID", as: MainConnection.self)
            private static let spacesForWindows = symbol("CGSCopySpacesForWindows", as: SpacesForWindows.self)
            private static let spaceType = symbol("CGSSpaceGetType", as: SpaceType.self)

            private typealias ManagedSpaces = @convention(c) (Int32) -> Unmanaged<CFArray>?
            private static let managedSpaces = symbol("CGSCopyManagedDisplaySpaces", as: ManagedSpaces.self)

            static func fullScreenSpaceCount() -> Int? {
                guard let connection, let managedSpaces,
                      let displays = managedSpaces(connection())?.takeRetainedValue() as? [[String: Any]] else { return nil }
                return displays.reduce(0) { n, d in
                    n + ((d["Spaces"] as? [[String: Any]]) ?? []).filter { ($0["type"] as? Int) == 4 }.count
                }
            }

            static func space(of window: NSWindow) -> LittleWindowActivation.Space {
                guard let connection, let spacesForWindows, let spaceType, window.windowNumber > 0,
                      let list = spacesForWindows(connection(), 7, [window.windowNumber] as CFArray)?.takeRetainedValue() as? [NSNumber]
                else { return .unknown }
                let cid = connection()
                return LittleWindowActivation.space(types: list.map { spaceType(cid, $0.uint64Value) })
            }
        }
        """
        let spacesResult = try runTranslator(fileName: "WindowSpaces.swift", source: spaces)
        XCTAssertEqual(spacesResult.status, 0, spacesResult.stderr)
        let spacesOut = try XCTUnwrap(spacesResult.output)
        XCTAssertFalse(spacesOut.contains("@convention(c)"))
        XCTAssertFalse(spacesOut.contains("CFArray"))
        XCTAssertFalse(spacesOut.contains("Unmanaged"))
        XCTAssertFalse(spacesOut.contains("dlsym"))
        XCTAssertTrue(spacesOut.contains("@MainActor"))
        XCTAssertTrue(spacesOut.contains("enum WindowSpaces {"))
        XCTAssertTrue(spacesOut.contains("static func fullScreenSpaceCount() -> Int? { nil }"))
        XCTAssertTrue(spacesOut.contains("static func space(of window: NSWindow) -> LittleWindowActivation.Space { .unknown }"))
        // Exact line count preserved inside #sourceLocation wrapper.
        let spacesInputLines = spaces.components(separatedBy: "\n").count
        let spacesOutputLines = spacesOut.components(separatedBy: "\n").count
        XCTAssertEqual(spacesOutputLines - 3, spacesInputLines)
        // Idempotent on second run.
        let spacesSecond = try runTranslator(fileName: "WindowSpaces.swift", source: spacesOut)
        XCTAssertEqual(spacesSecond.status, 0, spacesSecond.stderr)
        XCTAssertNil(spacesSecond.output)
    }

    func testStripsTopLevelInactiveEntryExpressionsForLibraryCompilation() throws {
        let source = """
        import AppKit

        func runCraApplication() {
            #if os(macOS)
            print("inside function stays")
            #endif
        }

        #if os(macOS)
        func macOnlyDeclarationStays() {}
        #endif

        #if !os(Windows)
        runCraApplication()
        #endif
        """
        let result = try runTranslator(fileName: "main.swift", source: source)
        XCTAssertEqual(result.status, 0, result.stderr)
        let out = try XCTUnwrap(result.output)
        XCTAssertTrue(out.contains("func runCraApplication()"))
        // Inside-function `#if os(macOS)` expression must remain untouched.
        XCTAssertTrue(out.contains(#"print("inside function stays")"#))
        // Top-level declaration-only `#if os(macOS)` block must remain untouched.
        XCTAssertTrue(out.contains("func macOnlyDeclarationStays() {}"))
        // Top-level `#if !os(Windows) runCraApplication() #endif` block must be stripped.
        XCTAssertFalse(out.contains("#if !os(Windows)"))
        XCTAssertFalse(out.contains("\nrunCraApplication()\n"))
        // Exact line count preserved inside `#sourceLocation` wrapper.
        let inputLines = source.components(separatedBy: "\n").count
        let outputLines = out.components(separatedBy: "\n").count
        XCTAssertEqual(outputLines - 3, inputLines)
        // Idempotent on second run.
        let second = try runTranslator(fileName: "main.swift", source: out)
        XCTAssertEqual(second.status, 0, second.stderr)
        XCTAssertNil(second.output)

        let multiClause = """
        func start() {}
        #if os(macOS)
        start()
        #else
        func windowsEntry() {}
        #endif
        """
        let multiResult = try runTranslator(fileName: "main.swift", source: multiClause)
        XCTAssertEqual(multiResult.status, 0, multiResult.stderr)
        let multiOut = try XCTUnwrap(multiResult.output)
        XCTAssertFalse(multiOut.contains("\nstart()\n"))
        XCTAssertTrue(multiOut.contains("func windowsEntry() {}"))
        XCTAssertEqual(multiOut.components(separatedBy: "\n").count - 3,
                       multiClause.components(separatedBy: "\n").count)
        let multiSecond = try runTranslator(fileName: "main.swift", source: multiOut)
        XCTAssertEqual(multiSecond.status, 0, multiSecond.stderr)
        XCTAssertNil(multiSecond.output)
    }

    func testStrictModeStillRejectsUnsupportedObjC() throws {
        let source = """
        import AppKit
        final class StrictDemo: NSObject {
            @objc func unused() {}
        }
        """
        let result = try runTranslator(mode: nil, fileName: "Strict.swift", source: source)
        XCTAssertNotEqual(result.status, 0)
        XCTAssertTrue(result.stderr.contains("Unsupported @objc declaration"))
    }
}
