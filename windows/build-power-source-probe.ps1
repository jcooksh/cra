#requires -Version 7.4
[CmdletBinding()]
param(
    [string] $OutputDirectory,
    [string] $FrameworkDirectory,
    [string] $UpstreamSourceRoot
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-StrictMode -Version Latest
if (!$IsWindows) { throw 'The power-source probe requires Windows x64.' }
$repo = Split-Path $PSScriptRoot -Parent
if (!$UpstreamSourceRoot) { $UpstreamSourceRoot = $repo }
$UpstreamSourceRoot = (Resolve-Path -LiteralPath $UpstreamSourceRoot).Path
if (!$OutputDirectory) { $OutputDirectory = Join-Path $repo 'build/windows-power-source-probe' }
if (!$FrameworkDirectory) { $FrameworkDirectory = Join-Path $repo 'build/windows-frameworks/intermediate' }
if (!(Test-Path -LiteralPath (Join-Path $FrameworkDirectory 'AppKit.swiftmodule') -PathType Leaf)) {
    throw 'Point FrameworkDirectory at the AppKit module built by windows/build.ps1.'
}
$output = [IO.Path]::GetFullPath($OutputDirectory)
$work = Join-Path $output 'intermediate'
$app = Join-Path $output 'app'
$null = New-Item -ItemType Directory -Path $work, $app -Force

if (!(Get-Command cl.exe -ErrorAction SilentlyContinue) -or !(Get-Command dumpbin.exe -ErrorAction SilentlyContinue)) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    if (!(Test-Path -LiteralPath $vswhere)) { throw 'Visual Studio x64 C++ build tools are required.' }
    $vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath |
        Select-Object -First 1
    if (!$vs) { throw 'Visual Studio x64 C++ build tools are required.' }
    Import-Module (Join-Path $vs 'Common7/Tools/Microsoft.VisualStudio.DevShell.dll')
    Enter-VsDevShell -VsInstallPath $vs -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64' | Out-Null
}

. (Join-Path $PSScriptRoot 'SwiftToolchain.ps1')
$swift = Find-CraSwiftCompiler

$frameworks = Join-Path $PSScriptRoot 'Frameworks'
$module = Join-Path $frameworks 'IOKitPowerSources'
$native = Join-Path $module 'Native'
$object = Join-Path $work 'PowerSource.obj'
& (Get-Command cl.exe).Source /nologo /c /MD /O2 /std:c17 /utf-8 "/Fo$object" (Join-Path $native 'PowerSource.c')

$common = @('-target', 'x86_64-unknown-windows-msvc', '-swift-version', '5', '-I', $work, '-I', $native,
    '-I', [IO.Path]::GetFullPath($FrameworkDirectory), '-module-cache-path', (Join-Path $work 'module-cache'))
foreach ($path in 'WinHost', 'CoreGraphics/WindowsDrawing/include', 'AppKit/Drawing/include', 'SwiftUI/Drawing/include', 'UniformTypeIdentifiers/Native') {
    $common += '-I', (Join-Path $frameworks $path)
}
$power = Join-Path $work 'IOKitPowerSources.obj'
& $swift @common -parse-as-library -enable-testing -static -emit-object -emit-module -module-name IOKitPowerSources `
    -emit-module-path (Join-Path $work 'IOKitPowerSources.swiftmodule') -o $power (Join-Path $module 'PowerSources.swift')

$ioKit = Join-Path $work 'IOKit.obj'
& $swift @common -parse-as-library -static -emit-object -emit-module -module-name IOKit `
    -emit-module-path (Join-Path $work 'IOKit.swiftmodule') -o $ioKit (Join-Path $frameworks 'IOKit/PowerSources.swift')
$source = (Get-Item -LiteralPath (Join-Path $UpstreamSourceRoot 'Sources/Cra/Services/PowerSource.swift')).FullName
$compiled = Join-Path $work 'PowerSourceCompatibilityChecks.exe'
& $swift @common -parse-as-library -whole-module-optimization -emit-executable -module-name PowerSourceCompatibilityChecks `
    -o $compiled $source (Join-Path $PSScriptRoot 'Tests/PowerSourceCompatibility/main.swift') $ioKit $power $object `
    -Xlinker PowrProf.lib
$executable = Join-Path $app 'PowerSourceCompatibilityChecks.exe'
Copy-Item -LiteralPath $compiled -Destination $executable -Force
Copy-CraSwiftRuntime $swift $executable $app
Write-Host "Built Windows power-state and notification checks in $app."
