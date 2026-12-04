import Foundation
import WinSDK
@_spi(WinRTImplements) import WindowsFoundation
@_spi(WinRTInternal) @_spi(WinRTImplements) import WinUI

/// Initializes the supported framework-dependent Windows App Runtime before WinUI activation.
private final class CraWinRTBootstrap {
    private typealias BootstrapInitialize = @convention(c) (
        UInt32, UnsafePointer<UInt16>?, PACKAGE_VERSION, UInt32
    ) -> Int32
    private typealias BootstrapShutdown = @convention(c) () -> Void

    private let library: HMODULE
    private let shutdown: BootstrapShutdown

    init() throws {
        let status = CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
        guard status >= 0 else { throw Self.failure("Could not initialize the Windows UI thread", status) }

        let flags = DWORD(LOAD_LIBRARY_SEARCH_APPLICATION_DIR) | DWORD(LOAD_LIBRARY_SEARCH_SYSTEM32)
        let module = Self.withWide("Microsoft.WindowsAppRuntime.Bootstrap.dll") { LoadLibraryExW($0, nil, flags) }
        guard let module else {
            let status = Int32(bitPattern: GetLastError())
            CoUninitialize()
            throw Self.failure("Could not load the Windows App Runtime bootstrap", status)
        }

        guard let initializeAddress = GetProcAddress(module, "MddBootstrapInitialize2"),
              let shutdownAddress = GetProcAddress(module, "MddBootstrapShutdown") else {
            FreeLibrary(module)
            CoUninitialize()
            throw Self.failure("The Windows App Runtime bootstrap is incomplete", -1)
        }

        let initialize = unsafeBitCast(initializeAddress, to: BootstrapInitialize.self)
        // Windows App SDK 2.x ignores the minor release in this ABI. Choose the newest
        // installed 2.x framework; Microsoft's servicing can update it independently.
        let result = initialize(0x0002_0000, nil, PACKAGE_VERSION(), 0)
        guard result >= 0 else {
            FreeLibrary(module)
            CoUninitialize()
            throw Self.failure("Install Windows App Runtime 2.0 to open Cra", result)
        }

        library = module
        shutdown = unsafeBitCast(shutdownAddress, to: BootstrapShutdown.self)
    }

    deinit {
        shutdown()
        FreeLibrary(library)
        CoUninitialize()
    }

    static func display(_ error: any Swift.Error) {
        withWide(error.localizedDescription) { description in
            withWide("Cra") { title in
                _ = MessageBoxW(nil, description, title, UINT(MB_OK | MB_ICONERROR))
            }
        }
    }

    static func writeSmokeFailure(_ error: any Swift.Error) -> Bool {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(where: { $0 == "--smoke" || $0 == "--model-smoke" }) else {
            return false
        }
        if arguments.indices.contains(index + 1) {
            let destination = URL(fileURLWithPath: arguments[index + 1])
            let payload: [String: Any] = ["passed": false, "error": error.localizedDescription]
            if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
                try? data.write(to: destination, options: .atomic)
            }
        }
        return true
    }

    private static func withWide<T>(_ value: String, _ body: (UnsafePointer<UInt16>) -> T) -> T {
        let units = Array(value.utf16) + [0]
        return units.withUnsafeBufferPointer { body($0.baseAddress!) }
    }

    private static func failure(_ message: String, _ status: Int32) -> NSError {
        let hex = String(format: "0x%08X", UInt32(bitPattern: status))
        return NSError(domain: "Cra.WindowsAppRuntime", code: Int(status),
                       userInfo: [NSLocalizedDescriptionKey: "\(message). (\(hex))"])
    }
}

/// Bridges the generated WinUI application lifecycle to Cra's Swift application subclass.
open class SwiftApplication: WinUI.Application, WinUI.IXamlMetadataProvider {
    private lazy var xamlMetadata = WinUI.XamlControlsXamlMetaDataProvider()

    public required override init() { super.init() }

    public final override func onLaunched(_ args: WinUI.LaunchActivatedEventArgs?) throws {
        guard let args else { return }
        resources.mergedDictionaries.append(WinUI.XamlControlsResources())
        onLaunched(args)
    }

    open func onLaunched(_ args: WinUI.LaunchActivatedEventArgs) {}
    open func onShutdown() {}

    public static func main() {
        #if canImport(CraUpdateHost)
        CraWindowsUpdates.initialize()
        #endif
        do {
            let runtime = try CraWinRTBootstrap()
            try withExtendedLifetime(runtime) {
                let _: WindowsFoundation.IActivationFactory = try WindowsFoundation.RoGetActivationFactory("Microsoft.UI.Xaml.Application")
                var application: SwiftApplication?
                try WinUI.Application.start { _ in application = Self.init() }
                application?.onShutdown()
                application = nil
            }
        } catch {
            if !CraWinRTBootstrap.writeSmokeFailure(error) { CraWinRTBootstrap.display(error) }
            ExitProcess(1)
        }
    }

    public override func queryInterface(_ iid: WindowsFoundation.IID) -> IUnknownRef? {
        typealias MetadataProviderWrapper = WinUI.__ABI_Microsoft_UI_Xaml_Markup.IXamlMetadataProviderWrapper
        guard iid == MetadataProviderWrapper.IID else { return super.queryInterface(iid) }
        return MetadataProviderWrapper(self)?.queryInterface(iid)
    }

    public func getXamlType(_ type: WinUI.TypeName) throws -> WinUI.AnyIXamlType! {
        try xamlMetadata.getXamlType(type)
    }

    public func getXamlType(_ name: String) throws -> WinUI.AnyIXamlType! {
        try xamlMetadata.getXamlType(name)
    }

    public func getXmlnsDefinitions() throws -> [WinUI.XmlnsDefinition] {
        try xamlMetadata.getXmlnsDefinitions()
    }
}
