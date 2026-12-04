import Foundation
import WinSDK
@_spi(WinRTInternal) import WebView2Core
import WindowsFoundation

/// Resolves WebView2's own app-local WinRT factories. The Windows App SDK package graph
/// can register these classes without supplying the WebView2 Core DLL.
enum CraWebView2Environment {
    private typealias FactoryFunction = @convention(c) (
        WinSDK.HSTRING?, UnsafeMutablePointer<UnsafeMutableRawPointer?>?
    ) -> WinSDK.HRESULT

    // WinRT objects may outlive their factory calls, so keep the DLL loaded for the process.
    private static let factoryFunction = Result<FactoryFunction, any Swift.Error> {
        var executable = [UInt16](repeating: 0, count: 32_768)
        let capacity = executable.count
        let length = executable.withUnsafeMutableBufferPointer {
            GetModuleFileNameW(nil, $0.baseAddress, DWORD(capacity))
        }
        guard length > 0, Int(length) < capacity else {
            throw win32Failure("Could not identify the Cra executable directory", GetLastError())
        }
        let path = String(decoding: executable.prefix(Int(length)), as: UTF16.self)
        guard let separator = path.lastIndex(of: "\\") else {
            throw failure("Could not identify the Cra executable directory")
        }
        let dll = path[...separator] + "Microsoft.Web.WebView2.Core.dll"
        let wide = Array(dll.utf16) + [0]
        let flags = DWORD(LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR) | DWORD(LOAD_LIBRARY_SEARCH_SYSTEM32)
        let module = wide.withUnsafeBufferPointer { LoadLibraryExW($0.baseAddress, nil, flags) }
        guard let module else {
            throw win32Failure("Could not load Cra’s WebView2 Core DLL", GetLastError())
        }
        guard let entry = GetProcAddress(module, "DllGetActivationFactory") else {
            let error = win32Failure("The WebView2 Core DLL does not export its WinRT factory", GetLastError())
            FreeLibrary(module)
            throw error
        }
        return unsafeBitCast(entry, to: FactoryFunction.self)
    }

    static func create(userDataFolder: String, extensionsEnabled: Bool = true) throws
        -> AnyIAsyncOperation<CoreWebView2Environment?> {
        typealias WebViewABI = WebView2Core.__ABI_Microsoft_Web_WebView2_Core
        let optionsFactory = WindowsFoundation.IActivationFactory(
            try factory("Microsoft.Web.WebView2.Core.CoreWebView2EnvironmentOptions"))
        let optionsInstance = try optionsFactory.ActivateInstance()
        let optionsABI: WebViewABI.ICoreWebView2EnvironmentOptions6 = try optionsInstance.QueryInterface()
        try optionsABI.put_AreBrowserExtensionsEnabled(extensionsEnabled)
        let options = CoreWebView2EnvironmentOptions(fromAbi: optionsInstance)

        let environmentFactory: WebViewABI.ICoreWebView2EnvironmentStatics = try factory(
            "Microsoft.Web.WebView2.Core.CoreWebView2Environment").queryInterface()
        guard let operation = try environmentFactory.CreateWithOptionsAsync("", userDataFolder, options) else {
            throw failure("WebView2 did not start creating the browser environment")
        }
        return operation
    }

    private static func factory(_ className: String) throws -> ComPtr<WinSDK.IUnknown> {
        let create = try factoryFunction.get()
        let name = try HString(className)
        // DllGetActivationFactory returns an owned IActivationFactory pointer. All COM
        // interfaces share its initial IUnknown slots, used here to hold and query it.
        let factory = try ComPtrs.initialize(to: WinSDK.IUnknown.self) { pointer in
            let result = create(name.get(), &pointer)
            guard result >= 0 else {
                throw failure("Could not activate \(className)", status: result)
            }
        }
        guard let factory else { throw failure("WebView2 returned no factory for \(className)") }
        return factory
    }

    private static func win32Failure(_ message: String, _ error: DWORD) -> NSError {
        failure(message, status: Int32(bitPattern: (error & 0xffff) | 0x8007_0000))
    }

    private static func failure(_ message: String, status: Int32 = Int32(bitPattern: 0x8000_4005)) -> NSError {
        let code = String(format: "0x%08X", UInt32(bitPattern: status))
        return NSError(domain: "Cra.WebView2", code: Int(status),
                       userInfo: [NSLocalizedDescriptionKey: "\(message). (\(code))"])
    }
}
