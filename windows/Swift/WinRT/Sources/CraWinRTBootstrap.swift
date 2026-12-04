import Foundation
import WinSDK
#if canImport(CraUpdateHost)
import CraUpdateHost
#endif
@_spi(WinRTImplements) import WindowsFoundation
@_spi(WinRTInternal) @_spi(WinRTImplements) import WinUI

/// Initializes the supported framework-dependent Windows App Runtime before WinUI activation.
private final class CraWinRTBootstrap {
    private typealias BootstrapInitialize = @convention(c) (
        UInt32, UnsafePointer<UInt16>?, PACKAGE_VERSION, UInt32
    ) -> Int32
    private typealias BootstrapShutdown = @convention(c) () -> Void
    // STATEREPOSITORY_E_DEPENDENCY_NOT_RESOLVED, reported when no matching package exists.
    private static let runtimeMissing = Int32(bitPattern: 0x8067_0016)

    private let library: HMODULE
    private let shutdown: BootstrapShutdown

    init() throws {
        let status = CoInitializeEx(nil, DWORD(COINIT_APARTMENTTHREADED.rawValue))
        guard status >= 0 else { throw Self.failure("Could not initialize the Windows UI thread", status) }
        var ready = false
        defer { if !ready { CoUninitialize() } }

        let flags = DWORD(LOAD_LIBRARY_SEARCH_APPLICATION_DIR) | DWORD(LOAD_LIBRARY_SEARCH_SYSTEM32)
        let module = Self.withWide("Microsoft.WindowsAppRuntime.Bootstrap.dll") { LoadLibraryExW($0, nil, flags) }
        guard let module else {
            let status = Int32(bitPattern: GetLastError())
            throw Self.failure("Could not load the Windows App Runtime bootstrap", status)
        }
        defer { if !ready { FreeLibrary(module) } }

        guard let initializeAddress = GetProcAddress(module, "MddBootstrapInitialize2"),
              let shutdownAddress = GetProcAddress(module, "MddBootstrapShutdown") else {
            throw Self.failure("The Windows App Runtime bootstrap is incomplete", -1)
        }

        let initialize = unsafeBitCast(initializeAddress, to: BootstrapInitialize.self)
        var minimum = PACKAGE_VERSION()
        minimum.Version = CraWindowsRuntimeBuildConfiguration.version
        var result = initialize(0x0002_0000, nil, minimum, 0)
        if result == Self.runtimeMissing {
            result = try Self.withRuntimeInstallLock {
                let current = initialize(0x0002_0000, nil, minimum, 0)
                guard current == Self.runtimeMissing else { return current }
                try Self.installRuntime()
                return initialize(0x0002_0000, nil, minimum, 0)
            }
        }
        guard result >= 0 else {
            throw Self.failure("Could not initialize the Windows App Runtime", result)
        }

        library = module
        shutdown = unsafeBitCast(shutdownAddress, to: BootstrapShutdown.self)
        ready = true
    }

    deinit {
        shutdown()
        FreeLibrary(library)
        CoUninitialize()
    }

    private static func withRuntimeInstallLock(_ operation: () throws -> Int32) throws -> Int32 {
        let mutex = withWide("Local\\Cra.WindowsAppRuntime.Install") { CreateMutexW(nil, false, $0) }
        guard let mutex else { throw failure("Could not start Windows App Runtime setup", Int32(bitPattern: GetLastError())) }
        defer { CloseHandle(mutex) }
        let result = WaitForSingleObject(mutex, 420_000)
        // WAIT_ABANDONED (0x80) also transfers ownership of the mutex.
        guard result == WAIT_OBJECT_0 || result == 0x80 else {
            throw failure("Could not wait for Windows App Runtime setup", Int32(bitPattern: result))
        }
        defer { ReleaseMutex(mutex) }
        return try operation()
    }

    private static func installRuntime() throws {
        #if canImport(CraUpdateHost)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("CraRuntime-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let installer = directory.appendingPathComponent("WindowsAppRuntimeInstall-x64.exe")
        guard let file = installer.withUnsafeFileSystemRepresentation({ path in path.map { String(cString: $0) } }) else {
            throw failure("Could not create a path for Windows App Runtime setup", runtimeMissing)
        }
        var error = [CChar](repeating: 0, count: 256)
        let succeeded = error.withUnsafeMutableBufferPointer { message in
            withWide(file) { path in
                CraInstallWindowsAppRuntime(CraWindowsRuntimeBuildConfiguration.installer, path,
                                            CraWindowsRuntimeBuildConfiguration.size, CraWindowsRuntimeBuildConfiguration.sha256,
                                            message.baseAddress, message.count)
            }
        }
        guard !succeeded else { return }
        let detail = error.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
        throw NSError(domain: "Cra.WindowsAppRuntime", code: Int(runtimeMissing), userInfo: [
            NSLocalizedDescriptionKey: "Could not install the Windows App Runtime. \(detail)"
        ])
        #else
        throw failure("Install Windows App Runtime 2.7 to open Cra", runtimeMissing)
        #endif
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
