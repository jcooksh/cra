#requires -Version 7.4
[CmdletBinding()]
param([Parameter(Mandatory)][string] $OutputDirectory)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-StrictMode -Version Latest

$root = Split-Path (Split-Path $PSScriptRoot -Parent) -Parent
$target = 'x86_64-unknown-windows-msvc'
$bridge = Join-Path $PSScriptRoot 'BrowserHost'
$output = [IO.Path]::GetFullPath($OutputDirectory)
$swift = (Get-Command swiftc.exe).Source

. (Join-Path $PSScriptRoot 'Toolchain.ps1')
Initialize-CraSwiftWindowsToolchain
$compiler = (Get-Command cl.exe).Source

$version = '1.0.4370.26'
$webViewDigest = '1c0dacac84b70109b3fd42f90c53a0ba942abc3a87590d7a4e0ccd86e4a06cf4'
$cache = Join-Path $PSScriptRoot ".build/webview2-$version"
$sdk = Join-Path $cache 'sdk'
$sdkArchive = Join-Path $cache 'webview2.zip'
$sdkUrl = "https://api.nuget.org/v3-flatcontainer/microsoft.web.webview2/$version/microsoft.web.webview2.$version.nupkg"
if (!(Test-Path -LiteralPath $sdkArchive)) {
    $null = New-Item -ItemType Directory -Path $cache -Force
    Invoke-WebRequest -Uri $sdkUrl -OutFile "$sdkArchive.partial" -TimeoutSec 120
    if ((Get-FileHash -LiteralPath "$sdkArchive.partial").Hash -ne $webViewDigest) {
        Remove-Item -LiteralPath "$sdkArchive.partial" -Force
        throw 'The WebView2 SDK download does not match its pinned SHA-256.'
    }
    Move-Item -LiteralPath "$sdkArchive.partial" -Destination $sdkArchive
}
if ((Get-FileHash -LiteralPath $sdkArchive).Hash -ne $webViewDigest) {
    throw "Cached WebView2 SDK is invalid. Remove $sdkArchive and retry."
}
if (!(Test-Path -LiteralPath (Join-Path $sdk 'build/native/x64/WebView2Loader.dll.lib'))) {
    Expand-Archive -LiteralPath $sdkArchive -DestinationPath $sdk -Force
}

$stage = Join-Path ([IO.Path]::GetTempPath()) "cra-native-swift-$([guid]::NewGuid())"
$null = New-Item -ItemType Directory -Path $stage
try {
    $object = Join-Path $stage 'CraWebViewHost.obj'
    $includes = Join-Path $sdk 'build/native/include'
    $loader = Join-Path $sdk 'build/native/x64/WebView2Loader.dll'
    $includeFlag = '/I' + $includes
    & $compiler /nologo /c /std:c++17 /EHsc /MD $includeFlag "/Fo$object" (Join-Path $bridge 'CraWebViewHost.cpp')

    $core = Join-Path $root 'Packages/CraCore/Sources/CraCore'
    $coreFiles = @(
        'ArchiveLimit', 'CloseSuccessor', 'DesktopSidebar', 'SidebarDocument', 'SidebarEdits',
        'SpaceTheme', 'SpaceIcon', 'FaviconKey', 'FolderSymbol', 'LiveFolderModel',
        'LiveFolderPluginConfiguration', 'LiveFolderPluginOutput', 'TabCustomIcon', 'GitLabLiveClient',
        'LiveFolderPlugin', 'TypedURL', 'ChromePageAddress', 'IDNDisplay', 'SearchEngine', 'PinnedNavigation'
    ) | ForEach-Object { Join-Path $core "$_.swift" }
    $appFiles = @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'Sources') -Filter '*.swift' | ForEach-Object FullName)
    $exe = Join-Path $stage 'Cra.exe'
    $swiftOptions = @(
        '-O', '-parse-as-library', '-target', $target, '-module-name', 'CraWindows', '-I', $bridge, '-o', $exe,
        '-Xlinker', "$loader.lib", '-Xlinker', 'user32.lib', '-Xlinker', 'gdi32.lib',
        '-Xlinker', 'ole32.lib', '-Xlinker', '/SUBSYSTEM:WINDOWS', '-Xlinker', '/ENTRY:mainCRTStartup'
    )
    & $swift @swiftOptions @appFiles @coreFiles $object
    Copy-Item -LiteralPath $loader -Destination $stage
    Copy-Item -LiteralPath (Join-Path $sdk 'LICENSE.txt') -Destination (Join-Path $stage 'WEBVIEW2-LICENSE.txt')
    Copy-Item -LiteralPath (Join-Path $root 'LICENSE') -Destination (Join-Path $stage 'LICENSE.txt')
    Get-ChildItem -LiteralPath (Join-Path $root 'windows/Core') -Filter 'SWIFT*-LICENSE.txt' |
        Copy-Item -Destination $stage

    Copy-CraSwiftRuntime $swift $exe $stage

    $null = New-Item -ItemType Directory -Path $output -Force
    Get-ChildItem -LiteralPath $stage -File |
        Where-Object Extension -In '.dll', '.exe', '.txt' |
        Copy-Item -Destination $output -Force
    Write-Host "Built the native Swift Windows checkpoint in $output."
} finally {
    Remove-Item -LiteralPath $stage -Recurse -Force
}
