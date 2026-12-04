# Cra for Windows

Cra's Windows preview lives alongside the macOS app. It uses WPF and the Evergreen Microsoft Edge WebView2 Runtime. Windows 10 22H2 and Windows 11 x64 are the initial targets. WebView2 has its own update service for Chromium fixes. Cra's application updater uses Velopack and a release feed authenticated by a public key embedded in the installer.

The Windows and macOS apps compile the same Swift sources for address resolution, pinned navigation, link matching, and Arc sidebar parsing. Windows runs those sources through the bundled CraCore helper. The operating systems each have a native shell, page host, profile store and installer.

## Build and test

Use the .NET 10 SDK and PowerShell 7. Windows release builds also need Swift for Windows and a Visual Studio x64 developer shell with a Windows SDK.

```powershell
dotnet publish windows/Cra.Windows/Cra.Windows.csproj -c Release -r win-x64 --self-contained -o build/windows/dev
./scripts/build-windows-core.ps1 -OutputDirectory build/windows/dev
./scripts/test-windows-browser.ps1 -AppPath build/windows/dev/Cra.exe -RequireSharedCore
./scripts/test-windows-update.ps1
```

The browser test runs in a signed-in Windows desktop session using a disposable profile and local fixtures. The update test installs a separate test package, rejects a modified feed, downloads a valid signed release, closes Cra to apply it, then starts the replacement. See the [release guide](../docs/release.md) for production signing and publication.

## Feature coverage

| Area | Windows preview |
| --- | --- |
| Browsing | Spaces, pinned and favorite tabs, Today and auto-archive, pinned folders, command bar, split view, keyboard shortcuts, history and archive |
| Windows and profiles | Little Windows, Peek, separate WebView2 profiles, private windows, default-browser registration, domain routing |
| Web features | Back/forward, find, print, downloads, capture, third-party tracker blocking, developer tools, Picture-in-Picture where the player supports it, unpacked WebView2 extensions |
| Import | HTML bookmarks, Arc sidebar and accompanying archive with the Swift helper |
| Library | Downloads, Spaces, History, Archive, CSS boosts, text and link easels |
| Outstanding parity | Apple Intelligence features, Chrome Web Store installation, full Arc/browser credential migration, visual Easel canvas, live folders, rich Boost editor, shortcut customization and synchronization. Protected-media playback needs service-by-service Windows verification. |

Local preview packages built with `-SkipSharedCore` omit the helper and Arc import. Preview updater feeds point to a local test endpoint. The official macOS updater, Windows release assets and Windows feed can be published together once the project owner adopts and configures the Windows release job.
