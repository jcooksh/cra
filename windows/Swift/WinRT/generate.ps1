[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $OutputDirectory,
    [string] $CacheDirectory = (Join-Path $env:LOCALAPPDATA 'Cra\Build\NuGet'),
    [string] $SwiftWinRTPath
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'Generating Cra WinRT projections requires Windows.'
}
$config = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'projections.json') | ConvertFrom-Json
$output = [IO.Path]::GetFullPath($OutputDirectory)
$cache = [IO.Path]::GetFullPath($CacheDirectory)
New-Item -ItemType Directory -Force -Path $cache, $output | Out-Null

# Pin the same inputs for every build. The packages are generated inputs only, separate from
# the Windows App Runtime that the app's installer deploys.
$pins = [ordered] @{
    'TheBrowserCompany.SwiftWinRT' = $config.generator
    'Microsoft.Windows.SDK.Contracts' = $config.windowsSdkContracts
    'Microsoft.WindowsAppSDK.Foundation' = $config.windowsAppSdk
    'Microsoft.WindowsAppSDK.InteractiveExperiences' = $config.windowsAppSdk
    'Microsoft.WindowsAppSDK.WinUI' = $config.windowsAppSdk
    'Microsoft.Web.WebView2' = $config.webView2
}

$nuget = Join-Path $cache 'nuget.exe'
if (!(Test-Path -LiteralPath $nuget -PathType Leaf)) {
    Invoke-WebRequest -UseBasicParsing 'https://dist.nuget.org/win-x86-commandline/latest/nuget.exe' -OutFile $nuget
}
$packages = Join-Path $cache 'packages'
$restoreDirectory = Join-Path $cache ('restore-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $restoreDirectory | Out-Null
try {
    $packagesConfig = Join-Path $restoreDirectory 'packages.config'
    $entries = $pins.GetEnumerator() | ForEach-Object { '  <package id="{0}" version="{1}" />' -f $_.Key, $_.Value }
    (@('<?xml version="1.0" encoding="utf-8"?>', '<packages>') + $entries + '</packages>') |
        Set-Content -LiteralPath $packagesConfig -Encoding ascii
    & $nuget restore $packagesConfig -PackagesDirectory $packages -NonInteractive -Verbosity quiet `
        -Source 'https://api.nuget.org/v3/index.json'
    if ($LASTEXITCODE -ne 0) { throw "NuGet restore failed with exit code $LASTEXITCODE." }
}
finally {
    Remove-Item -LiteralPath $restoreDirectory -Recurse -Force
}

function PackagePath([string] $Id) {
    Join-Path $packages ('{0}.{1}' -f $Id, $pins[$Id])
}

# InteractiveExperiences carries several copies of the ABI metadata. Select its newest
# reference variant rather than handing the generator multiple definitions of the same class.
$metadata = @{}
foreach ($id in $pins.Keys) {
    if ($id -eq 'TheBrowserCompany.SwiftWinRT') { continue }
    $metadataFiles = Get-ChildItem -LiteralPath (PackagePath $id) -Recurse -Filter '*.winmd' -File
    foreach ($file in $metadataFiles) {
        $version = [Version] '0.0'
        if ($file.Directory.Name -match '^\d+\.\d+\.\d+\.\d+$') { $version = [Version] $file.Directory.Name }
        if (!$metadata.ContainsKey($file.Name) -or $metadata[$file.Name].Version -lt $version) {
            $metadata[$file.Name] = @{ Version = $version; File = $file.FullName }
        }
    }
}

$generator = if ($SwiftWinRTPath) { (Resolve-Path -LiteralPath $SwiftWinRTPath).Path }
    else { Join-Path (PackagePath 'TheBrowserCompany.SwiftWinRT') 'bin\swiftwinrt.exe' }
$response = Join-Path $output 'swift-winrt.rsp'
$arguments = @(('-output "{0}"' -f $output), '-log')
$arguments += $config.include | ForEach-Object { '-include ' + $_ }
$arguments += $config.exclude | ForEach-Object { '-exclude ' + $_ }
$arguments += $metadata.Keys | Sort-Object | ForEach-Object { '-input "{0}"' -f $metadata[$_].File }
$arguments | Set-Content -LiteralPath $response -Encoding ascii
& $generator ('@' + $response)
if ($LASTEXITCODE -ne 0) { throw "Swift/WinRT generation failed. See $(Join-Path $output 'swiftwinrt.log')." }

# Generation emits module sources. Provide the package manifest locally so the app imports
# fully generated modules without taking dependencies on the archived WinUI snapshots.
$sources = Join-Path $output 'Sources'
$modules = @('CWinRT', 'WindowsFoundation', 'UWP', 'WinAppSDK', 'WebView2Core', 'WinUI')
foreach ($module in $modules) {
    if (!(Test-Path -LiteralPath (Join-Path $sources $module) -PathType Container)) {
        throw "Swift/WinRT did not generate the required module $module."
    }
}

$targets = @('        .target(name: "CWinRT", publicHeadersPath: "include")')
foreach ($module in ($modules | Where-Object { $_ -ne 'CWinRT' })) {
    $imports = Get-ChildItem -Recurse -File -Filter '*.swift' -LiteralPath (Join-Path $sources $module) |
        Select-String -Pattern '^\s*(?:@\w+(?:\([^)]*\))?\s+)*import\s+(\w+)' |
        ForEach-Object { $_.Matches[0].Groups[1].Value } |
        Where-Object { $_ -ne $module -and $_ -in $modules } |
        Sort-Object -Unique
    $dependencies = ($imports | ForEach-Object { '"{0}"' -f $_ }) -join ', '
    $targets += '        .target(name: "{0}", dependencies: [{1}])' -f $module, $dependencies
}
$products = ($modules | Where-Object { $_ -ne 'CWinRT' } | ForEach-Object {
    '        .library(name: "{0}", targets: ["{0}"])' -f $_
}) -join ",`r`n"
$targets = $targets -join ",`r`n"
@"
// swift-tools-version: 5.10
// Generated by windows/Swift/WinRT/generate.ps1.
import PackageDescription

let package = Package(
    name: "CraWinRTBindings",
    products: [
$products
    ],
    targets: [
$targets
    ]
)
"@ | Set-Content -LiteralPath (Join-Path $output 'Package.swift') -Encoding ascii

$foundation = PackagePath 'Microsoft.WindowsAppSDK.Foundation'
$webView = PackagePath 'Microsoft.Web.WebView2'
$native = Join-Path $output 'Native'
New-Item -ItemType Directory -Force -Path $native | Out-Null
Copy-Item -LiteralPath (Join-Path $foundation 'include\MddBootstrap.h') -Destination $native
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'WebView2.WinRT.manifest') -Destination $native
foreach ($architecture in @('x64', 'arm64')) {
    $destination = Join-Path $native $architecture
    New-Item -ItemType Directory -Force -Path $destination | Out-Null
    Copy-Item -LiteralPath (Join-Path $foundation "lib\native\$architecture\Microsoft.WindowsAppRuntime.Bootstrap.lib") -Destination $destination
    Copy-Item -LiteralPath (Join-Path $foundation "runtimes\win-$architecture\native\Microsoft.WindowsAppRuntime.Bootstrap.dll") -Destination $destination
    Copy-Item -LiteralPath (Join-Path $webView "runtimes\win-$architecture\native_uap\Microsoft.Web.WebView2.Core.dll") -Destination $destination
}

Write-Output $output
