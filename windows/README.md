# Cra on Windows

The Windows compatibility layer implements the framework APIs used by Cra’s Swift source. Win32 handles windows and input, GDI+ draws shapes and transparency layers, and Windows Imaging Component decodes the original brand artwork.

`windows/upstream-source-commit.txt` pins the Mac source revision used by the Windows application build. Run `python windows/verify-upstream-sources.py` in a Git checkout with that commit available. The check compares the working files in `Sources/Cra` and `Packages/CraCore` to the pinned Git tree, including ignored and untracked files. The default application build runs this check before translating sources and before staging its output. Windows compatibility code lives under `windows/`. Generated Swift stays in the build directory.

## How an upstream change reaches Windows

Both engine builds include the Chromium backports listed in
`engine/chromium/patches/series-security`. Add shared security fixes there so
both binaries receive them from the same source commit.

Both builds read the same application and CraCore source trees. On this branch, merging eight upstream commits through `37dd8d5c` brought across the four-pane split grid. The same 35 upstream tests for seven affected features passed on macOS and on a physical Windows desktop. The new power-saving option also added an IOKit dependency. Cra’s original power service now uses Windows AC/DC notifications through a framework adapter. The Windows test observed AC power and an actual system notification. [Split grid](../Packages/CraCore/Sources/CraCore/SplitGridLayout.swift), [original power service](../Sources/Cra/Services/PowerSource.swift)

The next 22 upstream commits, through `407f369c`, added Notify Me and changed how Split View closes an empty pane. All 232 selected upstream test cases passed on both macOS and a physical x64 Windows desktop, including cases for page watches, app links, tab placement and the sidebar model. Notify Me used a Foundation API that the Windows adapter lacked. Adding named relative dates let the original code display “yesterday” and brought all 559 CraCore files through the Windows compiler. The full Windows application still needs the checks described below.

An update that uses an additional macOS API needs a Windows implementation and tests. An installed browser also needs a release built from that revision, a signed package and a successful upgrade from the preceding version. These are separate checks from compiling shared Swift.

## Build and run the checks

Use x64 Windows, Swift 6.4.3, PowerShell 7.4 or newer, Python 3.9 or newer, Visual Studio C++ build tools and the Windows SDK. The build verifies the SHA-256 of its pinned zlib source. The SwiftSyntax translator emits generated source into the build directory and preserves the original source locations. [Swift for Windows](https://www.swift.org/install/windows/)

To check a release without generating adapted Swift, pass its Git checkout as `-UpstreamSourceRoot`. The build enumerates tracked Swift files in the release commit, compares the working bytes with their Git blobs, and passes the verified paths directly to Swift alongside the Windows framework support files.

```powershell
git -c core.autocrlf=false clone --depth 1 --branch v0.1.67 https://github.com/VictorKildahl/cra.git ./upstream-cra
./windows/build.ps1 -CheckApplication -UpstreamSourceRoot ./upstream-cra -OutputDirectory ./build/windows-untouched
```

The keyboard and power-source probes also accept `-UpstreamSourceRoot`. They exercise the original `Carbon.HIToolbox` and `IOKit.ps` imports and the native Windows services they use. The full v0.1.67 check still encounters Objective-C interop gaps in the Windows toolchain.

From the repository root on Windows, build the test executables with the complete CraCore library.

```powershell
./windows/build.ps1 -OutputDirectory ./build/windows-frameworks -FullCore -IncludeTranslatedControls
```

Run them as the user signed in at the Windows desktop. The desktop runner verifies the window and stores a receipt for each passing executable.

```powershell
$bin = './build/windows-frameworks/app'
foreach ($test in 'CraFrameworkTests', 'CraInfoBarTests', 'CraLibraryAnimationTests', 'CraMenuTests') {
    ./windows/Tests/run-on-desktop.ps1 -Executable "$bin/$test.exe" -ResultDirectory ./build/windows-receipts
}
```

## Windows behavior verified

| Check | What was observed on the Windows desktop | Original Swift source |
| --- | --- | --- |
| `CraFrameworkTests.exe` | The split divider and DevTools handle responded to dragging. Sidebar wheel paging, tooltip hit-testing and the SwiftUI brand mark ran. The renderer produced two-color pixels for all six Library icons and verified clipping and transparency. | [Split divider](../Sources/Cra/UI/SplitView/SplitDraggerHandleView.swift), [DevTools handle](../Sources/Cra/UI/DevToolsResizeHandle.swift), [sidebar wheel](../Sources/Cra/UI/Windows/SidebarWheel.swift), [tooltip hit test](../Sources/Cra/UI/TooltipCover.swift), [brand mark](../Sources/Cra/UI/BrandMark.swift), [Library icons](../Packages/CraCore/Sources/CraCore/LibraryRailIcons.swift) |
| `CraInfoBarTests.exe` | The information bar drew its message and buttons, dispatched actions, and ignored releases outside a control or following capture cancellation. | [Information bar](../Sources/Cra/UI/SplitView/InfoBarStrip.swift) |
| `CraLibraryAnimationTests.exe` | The glyph and rail views drew native pixels, produced intermediate and settled frames, and stopped an active animation when its view was removed. The test checked increasing display timestamps on the Windows UI thread and follows the machine’s Reduce Motion setting. | [Library glyph](../Sources/Cra/UI/Sidebar/LibraryGlyphView.swift), [Library rail views](../Sources/Cra/UI/Sidebar/LibraryRailIconView.swift) |
| `CraMenuTests.exe` | The Site Control Center More popup showed the original Unicode labels, separators and disabled New Boost row. Escape cancelled it, then a click picked All Site Settings and dispatched its callback. The check also opens Translate Options, selects Chinese (Traditional) from Choose Another Language, and verifies destruction of the native root and submenu handles. | [Site Control Center More menu](../Sources/Cra/UI/SiteControlCenterMenu.swift), [Translate Options menu](../Sources/Cra/UI/TranslateOptionsMenu.swift) |
| `CarbonCompatibilityChecks.exe` | The original keyboard service resolved keys on the active Windows layout. The original global hotkey received a registered Win32 shortcut from scoped test input and released it for reuse. | [Global shortcut](../Sources/Cra/Services/GlobalHotkey.swift), [keyboard layout](../Sources/Cra/Services/KeyboardLayoutCharacters.swift) |
| `PowerSourceCompatibilityChecks.exe` | The original battery service read AC status and received Windows’ initial power notification. Its debug override restored the observed state when cleared. | [Power source](../Sources/Cra/Services/PowerSource.swift) |

The full-core run also checks original application services. The persistence code saves and reopens JSON, retains the preceding version and quarantines damaged bytes. The scheduler delivers timers on the Windows UI thread and honors cancellation. The performance observer measures passes between native event-pump waits and reports stalls and hangs from the original Swift observer and watchdog. [Persistence](../Sources/Cra/Services/Persistence.swift), [log](../Sources/Cra/Services/CraLog.swift), [scheduler](../Sources/Cra/Services/Scheduler.swift), [main-loop observer](../Sources/Cra/Perf/MainLoopObserver.swift)

The original sidebar transparency preference reads Windows' Transparency effects setting through a Swift/WinRT projection of `Windows.UI.ViewManagement.UISettings`. The build pins The Browser Company's generator and the Windows SDK metadata by version and SHA-256. The foreground check reads the machine's current preference, verifies the native event subscription, and exercises Cra's override and reset. [Original transparency setting](../Sources/Cra/UI/ReduceTransparency.swift), [projection build](DisplayProjection.ps1)

The action and display-link selectors in these tests are translated to typed Swift callbacks during the build. The Windows `NSMenu` adapter supports popups and submenus with row enablement and explicit target-action dispatch. The original AppDelegate handles native menu shortcuts. Windows desktop checks cover Ctrl+Q, its quit veto, and right-click, middle-click and mouse side-button dispatch. The original source files are the translator inputs. The translator reports unsupported selector forms.

## CraCore unit tests

After building with `-FullCore`, run Swift Testing against that library and the original test sources and fixtures. The script reports excluded source files and their reasons, records test failures in `build/windows-core-tests/CraCoreTests.xml`, and returns Swift Testing’s exit code. [Original tests](../Packages/CraCore/Tests/CraCoreTests), [Windows build script](build-core-tests.ps1)

```powershell
./windows/build-core-tests.ps1 -CoreBuildDirectory ./build/windows-frameworks
```

For a visible test from SSH, build first and launch the executable on the primary desktop of the signed-in user. The receipt records the foreground window and the result. The original Swift Testing report is stored next to it.

```powershell
./windows/build-core-tests.ps1 -CoreBuildDirectory ./build/windows-frameworks -BuildOnly
./windows/Tests/run-on-desktop.ps1 -Executable ./build/windows-core-tests/app/CraCoreTests.exe -ResultDirectory ./build/windows-receipts -SwiftTesting
```

Use `-Suite` with original test file names without the `.swift` extension to compile a focused set, including any shared test helpers those files use.

## CEF link summaries

The link-summary check runs Chromium Embedded Framework 156 with its sandbox enabled. On the Windows desktop it blocked direct and redirected requests to loopback before they reached the destination. It also verified both hops of an allowed redirect and returned the expected HTML. [Original link-summary fetcher](../Sources/Cra/Services/LinkSummaryFetch.swift), [Windows check](Tests/CEFLinkSummary/main.swift)

The build requires CMake 3.21 or newer and verifies the download against the pinned CEF SDK SHA-256. Build and run this check separately.

```powershell
./windows/build-cef-probe.ps1 -OutputDirectory ./build/windows-cef-probe
./windows/Tests/run-on-desktop.ps1 -Executable ./build/windows-cef-probe/app/CraCefLinkSummaryTests.exe -ResultDirectory ./build/windows-receipts
```

## Build the hosted application DLL

Run the product build from the repository root on Windows. The same original-source list drives `-CheckApplication -FullCore` and the product build.

```powershell
./windows/build.ps1 -BuildApplication -OutputDirectory ./build/windows-application `
    -ReleaseBaseURL $releaseBaseURL -ReleasePackageID $releasePackageID `
    -ReleasePublicKey $releasePublicKey
```

The update inputs are the HTTPS feed directory, Velopack package ID, and base64 DER P-256 public key used to verify feed signatures. A successful build puts `app/CraApp.dll` in the output directory after verifying its `CraStartWindowsBrowser` export. Build the launcher and assemble the matching Chromium and updater dependencies separately.

## Engine and installation

Apply the Windows engine patch series after verifying the pinned Chromium 159 checkout. Pass the Chromium `src` directory to the patch command. Run with `--dry-run` first to see the paths it would change.

```powershell
python engine/chromium/apply-patches.py <chromium-src> --windows --dry-run
python engine/chromium/apply-patches.py <chromium-src> --windows
```

The Windows series adds markers for externally hosted WebContents and hidden page-host windows. Chromium Views uses those markers to keep Chrome's hidden windows from attaching a hosted page or resetting its canvas color. The Windows DLL also registers Cra’s ready and shutdown callbacks with Chromium’s browser lifecycle. A Cra browser host must start with `--cra-hosted-browser --user-data-dir=<path>` in its native command line, register callbacks on the loaded DLL, and enter `ChromeMain` with Chromium’s sandbox broker. The directory must already exist and use its canonical absolute path. The engine rejects a directory that overlaps Chrome’s stock profile, a profile-directory registry override, and additional Chrome options or positional URLs. The registered browser skips first-run, default-browser and startup-window UI. A Swift host registers through `CraConfigureEngineLifecycleWithDispatch` on the thread that owns its main queue and enters `ChromeMain`. Chromium then waits on the Swift main-queue event and drains it on that same UI thread. The host keeps libdispatch loaded through `ChromeMain` and leaves the event wait to Chromium.

This contract needs the matching patched EXE, `chrome.dll` and `chrome_elf`. For a hosted launch, the EXE uses Chromium’s normal DLL loader and sandbox broker, validates the native arguments with `CraValidateEngineLaunch`, then loads `CraApp.dll` alongside the EXE. That DLL’s `CraStartWindowsBrowser` export receives the actual loaded engine module, the original Windows command line and a synchronous, one-shot entry to `ChromeMain` on the browser UI thread. The `CraStartWindowsBrowser` export registers Chromium’s lifecycle callbacks with Swift’s real main queue before entering the shared `runCraApplication` body. That body owns its normal startup and shutdown, and the native loop drains Swift work on the same thread. [Native entry ABI](../engine/chromium/cra/windows/browser_entry_win.h)

The installed launcher supplies the required hosted-browser and profile arguments. It passes app-only arguments as a JSON string array in `CRA_WINDOWS_APP_ARGUMENTS` so Swift can use them without changing Chromium’s native arguments. Velopack lifecycle invocations need their own entry before normal hosted launch, since updater flags do not satisfy the profile gate. Chromium launches without the Cra marker retain the usual browser and child paths.

The sandboxed CEF test uses Chromium 156 to exercise original page scheduling, navigation, script execution, title and HTTP status delivery, rendered pixels and browser closure in an isolated profile. Cra’s default Chromium 159 needs its patched Windows engine, including its profile and WebContents bridge. The matching upstream assets contain macOS frameworks. Protected-media playback also depends on Apple’s platform FairPlay service. [Page lifecycle build](build-cef-page-probe.ps1), [engine assets](https://github.com/VictorKildahl/cra/releases/tag/engine-159.0.8154.74-11), [protected media](../docs/protected-media.md)

### Prepare the pinned Windows Chromium checkout

Install Visual Studio 2026 x64/x86 C++ Build Tools with ATL/MFC. For the exact SDK, use Microsoft's **Windows SDK for Windows 11 (10.0.28000.2270)** standalone installer or ISO and select **Debugging Tools for Windows**. Chromium requires x64 Debugging Tools version 10.0.26100.3323 or newer. The preflight checks the headers and libraries under `10.0.28000.0`, the exact SDK version from `rc.exe`, and the debugger DLL version. Put Chromium's depot_tools on PATH. [SDK installer](https://go.microsoft.com/fwlink/?linkid=2370315), [SDK ISO](https://go.microsoft.com/fwlink/?linkid=2370316), [Chromium's pinned Windows requirements](https://chromium.googlesource.com/chromium/src/+/56b8dfb1212020fb234dd3e7f006197e4f520d06/docs/windows_build_instructions.md)

From the Cra checkout, run the read-only host check against a dedicated NTFS directory with at least 100 GB free. Sync in that directory. The second check validates the exact upstream HEAD, unchanged DEPS, required tool files, and Windows launcher and DLL declarations. It reports remaining disk space. Set `-MinimumFreeGB` if you have a measured space requirement for your build.

```powershell
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$cra = (Get-Location).Path
$root = 'C:\cra-chromium'
$null = New-Item -ItemType Directory -Path $root -Force
$pin = & "$cra/windows/check-chromium.ps1" -CheckoutRoot $root
$env:DEPOT_TOOLS_WIN_TOOLCHAIN = '0'
$env:vs2026_install = $pin.VisualStudio
Push-Location $root
try {
    gclient config --unmanaged 'https://chromium.googlesource.com/chromium/src.git'
    gclient sync --no-history -r "src@refs/tags/$($pin.ChromiumTag)"
    & "$cra/windows/check-chromium.ps1" -CheckoutRoot $root -VerifyCheckout
} finally {
    Pop-Location
}
```

`windows/build-chromium.ps1` checks the pin, applies Cra’s Windows patches, generates the x64 GN graph and builds `//chrome:chrome` with `//chrome:chrome_dll`. Use `-Plan` to inspect the patch changes without modifying the checkout. Subsequent builds recognize files generated by the previous application and preserve manual edits.

```powershell
./windows/build-chromium.ps1 -CheckoutRoot $root -Plan
./windows/build-chromium.ps1 -CheckoutRoot $root
```

The engine output is under `src/out/CraWindows`. With the launcher and original Swift application built, assemble the installer's application directory using the same release version as macOS.

```powershell
./windows/stage-application.ps1 -EngineDirectory "$root/src/out/CraWindows" -LauncherDirectory './build/windows-launcher/app' -ApplicationDirectory './build/windows-application/app' -OutputDirectory './build/windows-stage' -Version $version
```

The Windows Sparkle adapter validates a signed feed, checks package bytes and preserves the user’s download and quit choices. On a physical Windows desktop, Velopack installed component version 0.0.101. The original Swift updater discovered and verified 0.0.102 over HTTPS, saved state, quit Chromium and relaunched the installed replacement. The check verifies the replacement version, automatic update preference, and a Chromium profile preference. [Reproduce the installed upgrade](Tests/InstalledUpgrade/README.md) [Updater implementation and release integration](Frameworks/Sparkle/README.md)

The Windows Security adapter verifies the embedded Authenticode signature on a candidate executable or on `Cra.exe` in a candidate install directory. The original newest-copy check compares the verified signer certificate's SHA-256 fingerprint. An updated copy must carry the same certificate to match. The verifier rejects multiple signatures.

```powershell
./windows/build-code-signing-probe.ps1 -TrustedExecutable <first-signed-exe> -OtherTrustedExecutable <second-signed-exe>
./windows/Tests/run-on-desktop.ps1 -Console -Executable ./build/windows-code-signing-probe/app/CodeSigningCompatibilityChecks.exe -ResultDirectory ./build/windows-receipts
```

Use two locally trusted executables with single embedded signatures from different certificates. The probe checks the original signer lookup against those expected certificates and rejects unsigned, tampered, untrusted and multiply signed copies.

## CI and release status

The Windows compatibility workflow uses Swift 6.4.3 to build the complete CraCore package and run original Swift tests. The compiler reads the macOS sources directly except where a Windows Foundation or Objective-C compatibility call is generated during the build. The workflow also runs the window and input checks when an interactive desktop is available. Enable **Also build and check the sandboxed CEF link summary** when manually dispatching the workflow. A maintainer can require **Full CraCore (Windows)** in the repository’s branch rules. [Workflow](../.github/workflows/windows-frameworks.yml), [CraCore package](../Packages/CraCore/Package.swift), [source translation](Translator/main.swift)

Use `./windows/build.ps1 -FullCore -CheckApplication -OutputDirectory ./build/windows-audit` to type-check the original browser target. The patched Chromium x64 executable and DLL have linked on Windows. The original Swift application still has compatibility gaps. The full browser still needs to link, pass feature tests on Windows, and upgrade between two full-product installations. The installed upgrade check above exercises a component with the production launcher and updater.

Maintainers can enable paired releases after preparing a Windows builder and configuring signing. With pairing enabled, publication requires signed Windows and macOS artifacts from the same commit and release version. Installed Windows copies use the configured signed release feed. [Release setup](../docs/release.md) · [Release workflow](../.github/workflows/release.yml)

The Windows application audit builds a static library from the pinned Swift Crypto package. The Swift compiler resolves Cra’s existing `CryptoKit` imports to that package’s `Crypto` module. The Swift compiler and Swift Package Manager versions must match. [Windows dependency pin](CryptoCompatibility/Package.resolved), [Swift Crypto](https://github.com/apple/swift-crypto)
