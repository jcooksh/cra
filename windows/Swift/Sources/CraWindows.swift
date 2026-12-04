import Foundation
import WinSDK

@MainActor
private var browser: BrowserWindow?

private func mainWindowProc(_ window: HWND?, _ message: UINT, _ wParam: WPARAM, _ lParam: LPARAM) -> LRESULT {
    if let window, let handled = MainActor.assumeIsolated({ browser?.process(window: window, message: message, wParam: wParam, lParam: lParam) }) {
        return handled
    }
    return DefWindowProcW(window, message, wParam, lParam)
}

@main
enum CraWindows {
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        if args.contains(where: { $0.hasPrefix("--veloapp-") }) { return }
        if let output = argument("--model-smoke", args) {
            let fixture = argument("--model-fixture", args).map { URL(fileURLWithPath: $0) }
            let preview = argument("--windows-preview-fixture", args).map { URL(fileURLWithPath: $0) }
            let passed = (try? DesktopModelSmoke.run(result: URL(fileURLWithPath: output), fixture: fixture,
                                                    windowsPreviewFixture: preview)) ?? false
            ExitProcess(passed ? 0 : 1)
        }
        let explicitRoot = argument("--data-root", args)
        let local = ProcessInfo.processInfo.environment["LOCALAPPDATA"] ?? NSHomeDirectory()
        let root = URL(fileURLWithPath: explicitRoot ?? local, isDirectory: true)
        let storage = explicitRoot == nil ? root.appendingPathComponent("Cra/Data", isDirectory: true) : root
        do {
            browser = try BrowserWindow(root: storage)
        } catch {
            report("Cra could not open its browser data. " + error.localizedDescription)
            return
        }
        guard let instance = GetModuleHandleW(nil) else { return }
        let name = "Cra.Windows.Swift"
        let initialized = CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
        guard initialized >= 0 else { report("Windows could not initialize the browser engine."); return }
        defer { CoUninitialize() }

        let shell = name.withWideCString { className -> HWND? in
            var windowClass = WNDCLASSW()
            windowClass.style = UINT(CS_DBLCLKS)
            windowClass.lpfnWndProc = mainWindowProc
            windowClass.hInstance = instance
            windowClass.lpszClassName = className
            windowClass.hCursor = LoadCursorW(nil, UnsafePointer<WCHAR>(bitPattern: 32512))
            guard RegisterClassW(&windowClass) != 0 else { return nil }
            let style = UInt32(truncatingIfNeeded: WS_POPUP) | UInt32(WS_THICKFRAME) | UInt32(WS_SYSMENU) |
                UInt32(WS_MINIMIZEBOX) | UInt32(WS_MAXIMIZEBOX)
            return "Cra".withWideCString { title in
                CreateWindowExW(0, className, title, style, 100, 86, 1232, 806, nil, nil, instance, nil)
            }
        }
        guard let shell else { report("Cra could not open a browser window."); return }
        browser?.attach(to: shell)
        _ = ShowWindow(shell, SW_SHOW)
        _ = UpdateWindow(shell)

        if let output = argument("--smoke", args), let url = argument("--smoke-url", args) {
            browser?.attachSmoke(result: URL(fileURLWithPath: output), url: url)
        }

        var message = MSG()
        while GetMessageW(&message, nil, 0, 0) {
            if browser?.handleKey(message) == true { continue }
            _ = TranslateMessage(&message)
            _ = DispatchMessageW(&message)
        }
        browser = nil
    }

    private static func argument(_ flag: String, _ args: [String]) -> String? {
        guard let index = args.firstIndex(of: flag), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }

    private static func report(_ text: String) {
        "Cra".withWideCString { heading in
            text.withWideCString { details in
                _ = MessageBoxW(nil, details, heading, UINT(MB_ICONERROR))
            }
        }
    }
}
