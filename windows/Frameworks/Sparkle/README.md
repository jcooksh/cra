# Windows Sparkle adapter

This module provides the `SPUUpdater` and user-driver surface used by Cra’s
`SoftwareUpdater.swift`. Its Windows backend checks the signed Velopack JSON
feed over HTTPS, verifies the P-256 signature through Windows CNG, and accepts
full update packages by signed size and SHA-256. Discovery and download are
separate. A verified package remains open without write or delete sharing
until process exit. Velopack startup auto-apply is disabled.

Generate `WindowsUpdateBuildConfiguration.swift` with
`windows/UpdateConfiguration.ps1`. Supply the release directory, package ID,
channel and public key when compiling the installed application. A build with
no release configuration has updates disabled. The native adapter reads the
compiled release directory. Sparkle’s macOS appcast and testing overrides do
not redirect the Windows update source.

At process entry, call `SPUWindowsLifecycle.initialize(requestApplicationQuit:)`
before initializing the application or opening user data. Wire its quit request
to the application’s usual quit flow. After any window or download blocker
declines the request, call `applicationDeclinedUpdateRelaunch()`. After the app
accepts termination, call `applyApprovedUpdateBeforeTermination()` and keep the
process alive until that call returns. Cra's shared startup and quit flow calls
these hooks on Windows, and the updater gets the installed version from Velopack.
The browser release still needs an installed upgrade check with its own windows,
idle status and downloads.

Use `windows/package-release.ps1` with Velopack CLI 1.2.161 to package the staged
Windows browser. Pass the release tag’s numeric version and the package ID,
channel and public key compiled into the app. Set `CRA_WINDOWS_FEED_PRIVATE_KEY`
to the matching base64 PKCS#8 P-256 key. `CRA_WINDOWS_SIGN_PARAMS` can supply
SignTool parameters for Authenticode. The script writes the installer, full
package, signed `Cra-updates-<channel>.json` and SHA-256 checksums into a new
directory. Publish the package and signed feed into the configured HTTPS release
directory together. `windows/build-launcher.ps1` stages `Cra.exe` and its
Velopack dependencies. The package also needs the Swift `CraApp.dll` and
Chromium's patched `CraHost.exe`, DLLs and resources.

`windows/build-release.ps1` runs the original Swift application build, native
launcher, pinned Chromium build, staging and packaging locally. It uses one
version, package ID, channel and public key throughout. Pass the same numeric
version used by the macOS release and publish the completed platform artifacts
together.

`windows/build-sparkle-probe.ps1` builds an isolated console check. It verifies a
signed fixture and package bytes through native CNG, compiles Cra’s original
`UpdateNotice.swift`, and runs consent and quit transitions using a fixture
handoff. It does not install a package, modify a release feed, or verify a browser
upgrade. A release gate still needs to install the actual Windows browser and
exercise its quit and update lifecycle against a newer build.
