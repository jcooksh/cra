#requires -Version 7.4
[CmdletBinding()]
param(
    [string] $OutputDirectory,
    [string] $VelopackArchive,
    [string] $ReleaseBaseURL,
    [string] $ReleasePackageID,
    [string] $ReleasePublicKey,
    [ValidatePattern('^[A-Za-z0-9._-]+$')][string] $ReleaseChannel = 'win-x64'
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-StrictMode -Version Latest
if (!$IsWindows) { throw 'This compatibility build requires Windows x64.' }
$repo = Split-Path $PSScriptRoot -Parent
if (!$OutputDirectory) { $OutputDirectory = Join-Path $repo 'build/windows-sparkle-probe' }
$output = [IO.Path]::GetFullPath($OutputDirectory)
$work = Join-Path $output 'intermediate'
$app = Join-Path $output 'app'
$null = New-Item -ItemType Directory -Path $work, $app -Force

. (Join-Path $PSScriptRoot 'UpdateConfiguration.ps1')
$config = Join-Path $work 'WindowsUpdateBuildConfiguration.swift'
Write-CraUpdateConfiguration -Path $config -ReleaseBaseURL $ReleaseBaseURL -ReleasePackageID $ReleasePackageID `
    -ReleasePublicKey $ReleasePublicKey -ReleaseChannel $ReleaseChannel

if (!(Get-Command cl.exe -ErrorAction SilentlyContinue) -or !(Get-Command dumpbin.exe -ErrorAction SilentlyContinue)) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    if (!(Test-Path -LiteralPath $vswhere)) { throw 'Visual Studio x64 C++ build tools are required.' }
    $vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath |
        Select-Object -First 1
    if (!$vs) { throw 'Visual Studio x64 C++ build tools are required.' }
    Import-Module (Join-Path $vs 'Common7/Tools/Microsoft.VisualStudio.DevShell.dll')
    Enter-VsDevShell -VsInstallPath $vs -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64' | Out-Null
}

$module = Join-Path $PSScriptRoot 'Frameworks/Sparkle'
. (Join-Path $PSScriptRoot 'NativeUpdateHost.ps1')
$updateHost = Build-CraNativeUpdateHost $work (Get-Command cl.exe).Source $VelopackArchive
Copy-Item -LiteralPath $updateHost.Runtime -Destination (Join-Path $app 'velopack_libc.dll') -Force
Copy-Item -LiteralPath $updateHost.License -Destination $app -Force

. (Join-Path $PSScriptRoot 'SwiftToolchain.ps1')
$swift = Find-CraSwiftCompiler
$common = @('-target', 'x86_64-unknown-windows-msvc', '-swift-version', '5', '-I', $work, '-I', $updateHost.Include,
    '-module-cache-path', (Join-Path $work 'module-cache'), '-whole-module-optimization')
$moduleSources = @(Get-ChildItem -LiteralPath $module -File -Filter '*.swift' | ForEach-Object FullName)
$moduleObject = Join-Path $work 'Sparkle.obj'
& $swift @common -parse-as-library -static -enable-testing -emit-object -emit-module -module-name Sparkle `
    -emit-module-path (Join-Path $work 'Sparkle.swiftmodule') -o $moduleObject @moduleSources $config

$test = Join-Path $PSScriptRoot 'Tests/SparkleCompatibility'
$original = Join-Path $repo 'Packages/CraCore/Sources/CraCore/UpdateNotice.swift'
$compiled = Join-Path $work 'SparkleCompatibilityChecks.exe'
$objects = $updateHost.Objects
& $swift @common -parse-as-library -emit-executable -module-name SparkleCompatibilityChecks -o $compiled `
    (Join-Path $test 'main.swift') (Join-Path $test 'SignedFixture.swift') $original `
    $moduleObject @objects -Xlinker $updateHost.Library -Xlinker bcrypt.lib -Xlinker winhttp.lib
$executable = Join-Path $app 'SparkleCompatibilityChecks.exe'
Copy-Item -LiteralPath $compiled -Destination $executable -Force
Copy-CraSwiftRuntime $swift $executable $app
Write-Host "Built Windows Sparkle compatibility checks in $app."
