# Windows framework port

Cra’s macOS Swift files are the application source for this port. The Windows toolchain builds framework modules with the APIs those files import. Win32 supplies native windows and input, GDI+ draws layers, and Windows Imaging Component decodes the original image assets.

## Build and test

Use x64 Windows, Swift 6.2.4, PowerShell 7.4 or newer, Visual Studio C++ build tools and the Windows SDK. The build fetches the pinned upstream zlib source and verifies its SHA-256. The optional action translator uses SwiftSyntax 602.0.0.

```powershell
pwsh ./windows/build.ps1 -OutputDirectory ./build/windows-frameworks -IncludeTranslatedControls
pwsh ./windows/Tests/run-on-desktop.ps1 -Executable ./build/windows-frameworks/app/CraFrameworkTests.exe -ResultDirectory ./build/receipts
pwsh ./windows/Tests/run-on-desktop.ps1 -Executable ./build/windows-frameworks/app/CraInfoBarTests.exe -ResultDirectory ./build/receipts
```

Run desktop tests as the user signed in at the Windows console. Each test checks that its window is foreground, maximized and on the primary monitor. Result files contain the observed assertions.

The direct test compiles the original split-view divider, DevTools resize handle, sidebar wheel handling, tooltip hit-testing and SwiftUI brand mark. It links the original CraCore source files listed in the test manifest. The second test uses the original Chromium information bar. A build-time syntax pass lowers its Objective-C target/action expression to typed Swift dispatch and preserves the source location. The translator diagnoses unsupported selector forms.

## Complete application build

```powershell
pwsh ./windows/build.ps1 -OutputDirectory ./build/windows-audit -CheckApplication
```

This diagnostic compiles the full original CraCore module and checks the complete browser target, including its real entry point. It reports missing APIs. The experimental test executables use disposable test windows. Building and launching the full browser, producing its Windows installer and verifying its installed update remain open.
