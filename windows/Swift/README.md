# Cra’s Swift Windows target

Cra’s Windows app target uses Swift. It reads the original CraCore `SidebarDocument`, `SidebarItem`, `TabData`, and `Space` models. Creation, pin navigation, archive placement, and the import readers share Swift source with macOS. The native WinUI presentation code is under `WinRT/Sources`.

## Build on Windows

Use Swift for Windows, an x64 Visual Studio C++ developer shell, a Windows SDK, and PowerShell 7. The build generates projections from pinned WinMD metadata using The Browser Company’s Swift/WinRT generator. Generated files stay outside the source tree.

```powershell
./windows/Swift/WinRT/build.ps1 -OutputDirectory build/windows/swift-winui
./windows/Swift/WinRT/install-runtime.ps1
./build/windows/swift-winui/Cra.exe
```

The build stages Swift runtime libraries and WebView2 activation metadata beside the executable. The runtime script installs the matching Microsoft Windows App Runtime for framework-dependent development builds.

## Verification

The `codex/windows-swift-candidate` branch builds in Windows CI from an exact commit. The workflow exercises canonical sidebar data using a Mac fixture and tests browser startup using a loopback page. The Swift Win32 checkpoint in `build.ps1` is an engine and compiler diagnostic. The release app target is `WinRT/build.ps1`.

The candidate stays outside the live update feed pending WinUI runtime, profile migration, feature, and signed upgrade checks.
