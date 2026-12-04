#requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $CheckoutRoot,
    [switch] $VerifyCheckout,
    [ValidateRange(0, 100000)][int] $MinimumFreeGB = $(if ($VerifyCheckout) { 0 } else { 100 })
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-StrictMode -Version Latest

if (!$IsWindows -or [Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'X64') {
    throw 'This check requires a native Windows x64 host.'
}

$repo = Split-Path $PSScriptRoot -Parent
$releaseScript = Get-Content -Raw -LiteralPath (Join-Path $repo 'scripts/fetch-engine.sh')
$pin = [regex]::Match($releaseScript, '(?m)^ENGINE_VERSION="\$\{ENGINE_VERSION:-([\d.]+)\}"')
if (!$pin.Success) { throw 'Could not read the Chromium version from scripts/fetch-engine.sh.' }
$tag = $pin.Groups[1].Value
$revision = (Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'chromium-revision.txt')).Trim()
if ($revision -cnotmatch '^[0-9a-f]{40}$') { throw 'Invalid Windows Chromium revision pin.' }

# Use the target volume even if the destination is under a mounted directory.
$workspace = Get-Item -LiteralPath $CheckoutRoot
if (!$workspace.PSIsContainer) { throw 'CheckoutRoot must be an existing directory that will contain src.' }
$volume = Get-Volume -FilePath $workspace.FullName
$failures = [Collections.Generic.List[string]]::new()
if ($volume.FileSystem -ne 'NTFS') { $failures.Add("Checkout volume must be NTFS. Found $($volume.FileSystem).") }
if ($volume.SizeRemaining -lt ($MinimumFreeGB * 1e9)) {
    $failures.Add("Checkout volume needs at least $MinimumFreeGB GB free for this step.")
}
Write-Host ('Checkout volume: {0}, {1:N2} GB free.' -f $volume.FileSystem, ($volume.SizeRemaining / 1e9))

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$visualStudio = if (Test-Path -LiteralPath $vswhere -PathType Leaf) {
    & $vswhere -latest -products '*' -version '[18.0,19.0)' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 Microsoft.VisualStudio.Component.VC.ATLMFC -property installationPath
}
if (!$visualStudio) { $failures.Add('Install Visual Studio 2026 x64/x86 C++ Build Tools and the ATL/MFC component.') }
foreach ($command in 'git.exe', 'gclient.bat', 'gn.bat', 'autoninja.bat') {
    if (!(Get-Command $command -ErrorAction SilentlyContinue)) { $failures.Add("Missing $command from PATH.") }
}

$kits = @(
    Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows Kits\Installed Roots' -Name KitsRoot10 -ErrorAction SilentlyContinue
    Get-ItemPropertyValue -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows Kits\Installed Roots' -Name KitsRoot10 -ErrorAction SilentlyContinue
) | Where-Object { $_ -and (Test-Path -LiteralPath (Join-Path $_ 'Include/10.0.28000.0') -PathType Container) } |
    Select-Object -First 1
if ($kits) {
    foreach ($file in 'Include/10.0.28000.0/um/windows.h', 'Lib/10.0.28000.0/um/x64/kernel32.lib', 'Lib/10.0.28000.0/um/x86/kernel32.lib') {
        if (!(Test-Path -LiteralPath (Join-Path $kits $file) -PathType Leaf)) {
            $failures.Add("Windows SDK 10.0.28000.2270 is required. Missing $file.")
        }
    }
    $resourceCompiler = Get-Item -LiteralPath (Join-Path $kits 'bin/10.0.28000.0/x64/rc.exe') -ErrorAction SilentlyContinue
    if (!$resourceCompiler -or $resourceCompiler.VersionInfo.FileVersionRaw -ne [version]'10.0.28000.2270') {
        $failures.Add('Install the pinned Windows SDK with x64 rc.exe version 10.0.28000.2270.')
    }
    $debugger = Get-Item -LiteralPath (Join-Path $kits 'Debuggers/x64/dbghelp.dll') -ErrorAction SilentlyContinue
    if (!$debugger -or $debugger.VersionInfo.FileVersionRaw -lt [version]'10.0.26100.3323') {
        $failures.Add('Install x64 Debugging Tools for Windows version 10.0.26100.3323 or newer.')
    }
} else {
    $failures.Add('Install Windows SDK 10.0.28000.2270 with x64 Debugging Tools for Windows.')
}
if ($failures.Count) { throw ($failures -join [Environment]::NewLine) }

if ($VerifyCheckout) {
    $src = Join-Path $workspace.FullName 'src'
    $actualRevision = & git.exe -C $src rev-parse HEAD
    if ($actualRevision -ne $revision) { throw "Expected Chromium $tag at $revision. Found $actualRevision." }
    $version = (Get-Content -LiteralPath (Join-Path $src 'chrome/VERSION')) -replace '^\w+=', ''
    if (($version -join '.') -ne $tag) { throw 'The verified Chromium revision does not match the Cra release pin.' }
    & git.exe --no-optional-locks -C $src diff --exit-code --quiet HEAD -- DEPS
    foreach ($file in 'buildtools/win/gn.exe', 'third_party/siso/cipd/siso.exe', 'third_party/llvm-build/Release+Asserts/bin/clang-cl.exe', 'third_party/rust-toolchain/bin/rustc.exe') {
        if (!(Test-Path -LiteralPath (Join-Path $src $file) -PathType Leaf)) {
            throw "Missing $file. Finish the pinned gclient sync with hooks enabled."
        }
    }
    $chrome = Get-Content -Raw -LiteralPath (Join-Path $src 'chrome/BUILD.gn')
    if ($chrome -notmatch '(?m)^if \(is_win\) \{\s+shared_library\("chrome_dll"\)' -or
        $chrome -notmatch '(?m)^\s*"app/chrome_exe_main_win\.cc",' -or
        $chrome -notmatch '(?m)^\s*"app/main_dll_loader_win\.cc",' -or
        $chrome -notmatch '(?m)^\s*":chrome_dll",') {
        throw 'The pinned Windows launcher and chrome_dll target were not found.'
    }
}

[pscustomobject]@{
    ChromiumTag = $tag
    ChromiumRevision = $revision
    VisualStudio = $visualStudio
    WindowsSDK = $kits
    NativeLaunchTarget = '//chrome:chrome'
    EngineTarget = '//chrome:chrome_dll'
    CheckoutVerified = [bool]$VerifyCheckout
}
