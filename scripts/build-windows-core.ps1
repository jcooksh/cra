#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $OutputDirectory
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$root = Split-Path $PSScriptRoot -Parent
$source = Join-Path $root 'Packages/CraCore/Sources/CraCore'
$bridge = @(Join-Path $root 'windows/Core/Bridge.swift'; Join-Path $root 'windows/Core/ArcImport.swift')
$files = @('AppLinks', 'ArcSidebarReader', 'ArcThemeImport', 'ChromePageAddress', 'ExtensionProfiles',
    'IDNDisplay', 'ImportedAddress', 'ImportReport', 'LinkRouting', 'PinnedNavigation', 'SearchEngine', 'SpaceTheme', 'TypedURL') |
    ForEach-Object { Join-Path $source "$_.swift" }
$swift = (Get-Command swiftc.exe -ErrorAction Stop).Source

# A regular shell (including a hosted runner's shell) might not expose MSVC tools yet.
if (-not (Get-Command dumpbin.exe -ErrorAction SilentlyContinue)) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    if (-not (Test-Path -LiteralPath $vswhere)) { throw 'Visual Studio C++ Build Tools are required.' }
    $installation = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath |
        Select-Object -First 1
    if (-not $installation) { throw 'Install the Visual Studio MSVC C++ build tools and Windows SDK.' }
    Import-Module (Join-Path $installation 'Common7/Tools/Microsoft.VisualStudio.DevShell.dll')
    Enter-VsDevShell -VsInstallPath $installation -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64'
}
$dumpbin = (Get-Command dumpbin.exe -ErrorAction Stop).Source
$target = 'x86_64-unknown-windows-msvc'
$infoJson = & $swift -print-target-info -target $target
if ($LASTEXITCODE -ne 0) { throw 'Swift target info failed.' }
$info = ($infoJson -join "`n") | ConvertFrom-Json

$destination = Join-Path ([IO.Path]::GetFullPath($OutputDirectory)) 'Core'
$null = New-Item -Path $destination -ItemType Directory -Force
$executable = Join-Path $destination 'CraCore.exe'
& $swift -O -target $target -module-name CraWindowsCore -o $executable @bridge @files
if ($LASTEXITCODE -ne 0) { throw 'Cra Core compilation failed.' }
foreach ($linkOutput in 'CraCore.exp', 'CraCore.lib') {
    $linkFile = Join-Path $destination $linkOutput
    if (Test-Path -LiteralPath $linkFile) { Remove-Item -LiteralPath $linkFile }
}

# Find app-local runtime dependencies in the Swift and MSVC installations. Windows system DLLs stay in Windows.
$swiftBin = Split-Path $swift -Parent
$swiftHome = Join-Path $env:LOCALAPPDATA 'Programs/Swift'
$runtimeVersion = [regex]::Match($info.compilerVersion, 'Swift version (\d+\.\d+(?:\.\d+)?)').Groups[1].Value
$runtimeDirectories = @(
    Join-Path $swiftHome "Runtimes/$runtimeVersion/usr/bin"
    Join-Path $env:ProgramFiles 'Swift/runtime-development/usr/bin'
    $info.paths.runtimeLibraryPaths
    $swiftBin
    $env:PATH -split ';' | Where-Object { $_ -match '[\\/]Swift[\\/]' }
    if ($env:VCToolsRedistDir) {
        Get-ChildItem (Join-Path $env:VCToolsRedistDir 'x64') -Directory -ErrorAction SilentlyContinue |
            Where-Object Name -Like 'Microsoft.VC*.CRT' | ForEach-Object FullName
    }
)
$runtimeDirectories = $runtimeDirectories | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) } |
    Select-Object -Unique

$pending = [System.Collections.Generic.Queue[string]]::new()
$visited = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
$pending.Enqueue($executable)
while ($pending.Count -gt 0) {
    $file = $pending.Dequeue()
    $imports = & $dumpbin /nologo /dependents $file
    if ($LASTEXITCODE -ne 0) { throw "Cannot read the runtime dependencies of $file." }
    foreach ($line in $imports) {
        if ($line -notmatch '^\s+([\w.+-]+\.dll)\s*$') { continue }
        $name = $Matches[1]
        if (-not $visited.Add($name) -or $name -match '^(api-ms-|ext-ms-)') { continue }
        $runtime = $runtimeDirectories | ForEach-Object { Join-Path $_ $name } |
            Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
        if ($runtime) {
            $copy = Join-Path $destination $name
            Copy-Item -LiteralPath $runtime -Destination $copy -Force
            $pending.Enqueue($copy)
        } elseif (-not (Test-Path (Join-Path ([Environment]::SystemDirectory) $name))) {
            throw "Could not find runtime dependency $name. Install the Swift and MSVC runtimes."
        }
    }
}

Get-ChildItem (Join-Path $root 'windows/Core') -Filter 'SWIFT*-LICENSE.txt' |
    Copy-Item -Destination $destination -Force

# Confirm the staged executable runs without the developer toolchain on PATH.
$previousPath = $env:PATH
try {
    $env:PATH = [Environment]::SystemDirectory
    $replyJson = '{"operation":"resolveAddress","input":"example.org"}' | & $executable
    if ($LASTEXITCODE -ne 0 -or -not $replyJson) { throw 'Staged Cra Core failed to start.' }
    $reply = $replyJson | ConvertFrom-Json
    if ($reply.address -ne 'https://example.org') { throw 'Staged Cra Core did not resolve its smoke-test address.' }

    $fixture = Join-Path $root 'Tests/Fixtures/Arc'
    $request = @{
        operation = 'importArc'
        input = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $fixture 'StorableSidebar.json')))
        context = [Convert]::ToBase64String([IO.File]::ReadAllBytes((Join-Path $fixture 'StorableArchiveItems.json')))
    } | ConvertTo-Json -Compress
    $importJson = $request | & $executable
    if ($LASTEXITCODE -ne 0 -or -not $importJson) { throw 'Staged Cra Core could not import the Arc fixture.' }
    $import = ($importJson | ConvertFrom-Json).imported
    if ($import.spaces.Count -ne 2 -or $import.archive.Count -ne 2 -or -not $import.spaces[1].today[0].split) {
        throw 'Staged Cra Core returned the wrong Arc import plan.'
    }
} finally {
    $env:PATH = $previousPath
}
