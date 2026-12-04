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

if ($ReleaseBaseURL -or $ReleasePackageID -or $ReleasePublicKey) {
    $uri = [uri] $ReleaseBaseURL
    if (!$uri.IsAbsoluteUri -or $uri.Scheme -ne 'https' -or $uri.UserInfo -or $uri.Query -or $uri.Fragment -or
        $ReleasePackageID -notmatch '^[A-Za-z0-9.]+$' -or $ReleasePublicKey -notmatch '^[A-Za-z0-9+/]+={0,2}$') {
        throw 'An HTTPS release directory, package ID, and base64 public key are required together.'
    }
}

if (!(Get-Command cl.exe -ErrorAction SilentlyContinue) -or !(Get-Command dumpbin.exe -ErrorAction SilentlyContinue)) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    if (!(Test-Path -LiteralPath $vswhere)) { throw 'Visual Studio x64 C++ build tools are required.' }
    $vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath |
        Select-Object -First 1
    if (!$vs) { throw 'Visual Studio x64 C++ build tools are required.' }
    Import-Module (Join-Path $vs 'Common7/Tools/Microsoft.VisualStudio.DevShell.dll')
    Enter-VsDevShell -VsInstallPath $vs -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64' | Out-Null
}

$archiveName = 'velopack_libc_1.2.161.zip'
$digest = '31de8f2cf05a47bd5328a9f98b0c41aec1582156f6075f1058b26941f7f17c20'
if (!$VelopackArchive) {
    $VelopackArchive = Join-Path $work $archiveName
    if (!(Test-Path -LiteralPath $VelopackArchive -PathType Leaf) -or
        (Get-FileHash -LiteralPath $VelopackArchive -Algorithm SHA256).Hash -ne $digest) {
        Invoke-WebRequest -Uri "https://github.com/velopack/velopack/releases/download/1.2.161/$archiveName" `
            -OutFile $VelopackArchive -TimeoutSec 120
    }
}
if ((Get-FileHash -LiteralPath $VelopackArchive -Algorithm SHA256).Hash -ne $digest) {
    throw 'The Velopack archive did not match the pinned SHA-256.'
}
$vendor = Join-Path $work 'Velopack'
if (!(Test-Path -LiteralPath (Join-Path $vendor 'include/Velopack.h') -PathType Leaf)) {
    Expand-Archive -LiteralPath $VelopackArchive -DestinationPath $vendor -Force
}

$module = Join-Path $PSScriptRoot 'Frameworks/Sparkle'
$native = Join-Path $module 'UpdateHost'
$include = Join-Path $native 'include'
$vendorInclude = Join-Path $vendor 'include'
$objects = foreach ($file in Get-ChildItem -LiteralPath $native -File -Filter '*.cpp') {
    $object = Join-Path $work ($file.BaseName + '.obj')
    & (Get-Command cl.exe).Source /nologo /c /MD /O2 /EHsc /std:c++17 /utf-8 "/I$include" "/I$vendorInclude" "/Fo$object" $file.FullName | Out-Host
    $object
}
$library = Join-Path $vendor 'lib/velopack_libc_win_x64_msvc.dll.lib'
Copy-Item -LiteralPath (Join-Path $vendor 'lib/velopack_libc_win_x64_msvc.dll') -Destination (Join-Path $app 'velopack_libc.dll') -Force
Copy-Item -LiteralPath (Join-Path $native 'VELOPACK-LICENSE.txt') -Destination $app -Force

$config = Join-Path $work 'WindowsUpdateBuildConfiguration.swift'
@"
enum WindowsUpdateBuildConfiguration {
    static let baseURL = $(ConvertTo-Json -InputObject ([string] $ReleaseBaseURL) -Compress)
    static let packageID = $(ConvertTo-Json -InputObject ([string] $ReleasePackageID) -Compress)
    static let publicKey = $(ConvertTo-Json -InputObject ([string] $ReleasePublicKey) -Compress)
    static let channel = "$ReleaseChannel"
    static let allowLoopbackHTTP = false
}
"@ | Set-Content -LiteralPath $config -Encoding utf8

. (Join-Path $PSScriptRoot 'SwiftToolchain.ps1')
$swift = Find-CraSwiftCompiler
$common = @('-target', 'x86_64-unknown-windows-msvc', '-swift-version', '5', '-I', $work, '-I', $include,
    '-module-cache-path', (Join-Path $work 'module-cache'), '-whole-module-optimization')
$moduleSources = @(Get-ChildItem -LiteralPath $module -File -Filter '*.swift' | ForEach-Object FullName)
$moduleObject = Join-Path $work 'Sparkle.obj'
& $swift @common -parse-as-library -static -enable-testing -emit-object -emit-module -module-name Sparkle `
    -emit-module-path (Join-Path $work 'Sparkle.swiftmodule') -o $moduleObject @moduleSources $config

$test = Join-Path $PSScriptRoot 'Tests/SparkleCompatibility'
$original = Join-Path $repo 'Packages/CraCore/Sources/CraCore/UpdateNotice.swift'
$compiled = Join-Path $work 'SparkleCompatibilityChecks.exe'
& $swift @common -emit-executable -module-name SparkleCompatibilityChecks -o $compiled `
    (Join-Path $test 'main.swift') (Join-Path $test 'SignedFixture.swift') $original `
    $moduleObject @objects -Xlinker $library -Xlinker bcrypt.lib -Xlinker winhttp.lib
$executable = Join-Path $app 'SparkleCompatibilityChecks.exe'
Copy-Item -LiteralPath $compiled -Destination $executable -Force
Copy-CraSwiftRuntime $swift $executable $app
Write-Host "Built Windows Sparkle compatibility checks in $app."
