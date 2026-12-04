# Windows Swift projections

Cra's Windows shell uses Swift/WinRT to project WinUI 3 and WebView2 APIs into Swift. The application compiles the same CraCore sidebar model and mutation sources as the macOS app. [Swift/WinRT](https://github.com/thebrowsercompany/swift-winrt)

`projections.json` pins the generator and SDK metadata. The Windows build generates the package with `generate.ps1`, then compiles the application and generated SwiftPM products with `build.ps1`.

```powershell
./windows/Swift/WinRT/build.ps1 -OutputDirectory ./build/winui
```

To inspect or compile the bindings on their own, generate them into a fresh build directory.

```powershell
./windows/Swift/WinRT/generate.ps1 -OutputDirectory ./build/CraWinRTBindings
swift build --package-path ./build/CraWinRTBindings --configuration release --target WinUI
```

The generated package exposes `WinUI`, `WebView2Core`, `WinAppSDK`, `WindowsFoundation`, and `UWP`. It contains the generated C ABI as the `CWinRT` target. For generator development, build the upstream `swiftwinrt` CMake target on Windows and pass the resulting executable as `-SwiftWinRTPath`. [Generator developer workflow](https://github.com/thebrowsercompany/swift-winrt#developer-workflow)

The application starts WinUI through the Microsoft App Runtime Bootstrap DLL and uses the installed Windows App Runtime 2.x framework. `generate.ps1` stages the corresponding bootstrap files, the WebView2 Core WinRT DLL, and its activation manifest. Build embeds that manifest in the application executable. Evergreen WebView2 remains a separate runtime prerequisite. [Windows App SDK deployment](https://learn.microsoft.com/en-us/windows/apps/package-and-deploy/unpackage-winui-app), [WebView2 Runtime distribution](https://learn.microsoft.com/en-us/microsoft-edge/webview2/concepts/distribution)
