[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SourceRoot,
    [Parameter(Mandatory)][string]$OutputFile
)
$ErrorActionPreference = 'Stop'
$source = [IO.File]::ReadAllText((Join-Path $SourceRoot 'Sources/Cra/App/AppDelegate.swift'))
$method = [regex]::Match($source, '(?ms)^    func autoUpdateBlocker\(\) -> String\? \{.*?^    \}')
if (!$method.Success) { throw 'The original AppDelegate.autoUpdateBlocker method was not found.' }

# Keep unrelated update blockers idle so the real HWND modality is the only changing condition.
$dependencies = @'
import AppKit

@MainActor enum DownloadHistory {
    static let shared = State()
    struct State { let hasRunningDownloads = false }
}
@MainActor enum PictureInPictureChrome {
    static let shared = State()
    struct State { let isPlaying = false }
}
@MainActor final class AppDelegate {
    let littleWindows: [NSWindow] = []
    let main = Main()
    struct Main { let isImportVisible = false }
'@

[IO.File]::WriteAllText($OutputFile, $dependencies + "`n" + $method.Value + "`n}`n")
