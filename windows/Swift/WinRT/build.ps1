#requires -Version 7.4
[CmdletBinding()]
param([Parameter(Mandatory)][string] $OutputDirectory)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-StrictMode -Version Latest

$windowsSwift = Split-Path $PSScriptRoot -Parent
$root = Split-Path (Split-Path $windowsSwift -Parent) -Parent
. (Join-Path $windowsSwift 'Toolchain.ps1')
Initialize-CraSwiftWindowsToolchain

$swift = (Get-Command swift.exe).Source
$swiftc = (Get-Command swiftc.exe).Source
$work = Join-Path ([IO.Path]::GetTempPath()) "cra-winui-$([guid]::NewGuid().ToString('N'))"
$bindings = Join-Path $work 'CraWinRTBindings'
$sources = Join-Path $work 'Sources/CraWinUI'
$stage = Join-Path $work 'Stage'
$null = New-Item -ItemType Directory -Path $sources, $stage -Force
try {
    & (Join-Path $PSScriptRoot 'generate.ps1') -OutputDirectory $bindings
    Copy-Item -Path (Join-Path $PSScriptRoot 'Sources/*.swift') -Destination $sources
    Copy-Item -LiteralPath (Join-Path $windowsSwift 'Sources/ModelSmoke.swift') -Destination $sources

    # Compile existing CraCore sources directly into the Swift executable.
    $core = Join-Path $root 'Packages/CraCore/Sources/CraCore'
    $coreFiles = @(
        'ArchiveLimit', 'CloseSuccessor', 'DesktopSidebar', 'SidebarDocument', 'SidebarEdits',
        'SpaceTheme', 'SpaceIcon', 'FaviconKey', 'FolderSymbol', 'LiveFolderModel',
        'LiveFolderPluginConfiguration', 'LiveFolderPluginOutput', 'TabCustomIcon', 'GitLabLiveClient',
        'LiveFolderPlugin', 'TypedURL', 'ChromePageAddress', 'IDNDisplay', 'SearchEngine', 'PinnedNavigation',
        'DesktopSidebarImport', 'AppLinks', 'ArcSidebarReader', 'ArcSpaceIcon', 'ArcThemeImport',
        'BookmarksHTML', 'ChromiumImportData', 'ExtensionProfiles', 'ImportedAddress', 'ImportReport'
    ) | ForEach-Object { Join-Path $core "$_.swift" }
    Copy-Item -LiteralPath $coreFiles -Destination $sources
    @'
// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "CraWinUIApp",
    products: [.executable(name: "Cra", targets: ["CraWinUI"])],
    dependencies: [.package(path: "CraWinRTBindings")],
    targets: [
        .executableTarget(
            name: "CraWinUI",
            dependencies: [
                .product(name: "WindowsFoundation", package: "CraWinRTBindings"),
                .product(name: "UWP", package: "CraWinRTBindings"),
                .product(name: "WinAppSDK", package: "CraWinRTBindings"),
                .product(name: "WinUI", package: "CraWinRTBindings"),
                .product(name: "WebView2Core", package: "CraWinRTBindings")
            ],
            linkerSettings: [
                .linkedLibrary("ole32"),
                .linkedLibrary("user32"),
                .unsafeFlags(["-Xlinker", "/SUBSYSTEM:WINDOWS", "-Xlinker", "/ENTRY:mainCRTStartup"])
            ]
        )
    ]
)
'@ | Set-Content -LiteralPath (Join-Path $work 'Package.swift') -Encoding utf8

    & $swift build --package-path $work --configuration release --product Cra --jobs 4
    $bin = (& $swift build --package-path $work --configuration release --show-bin-path | Select-Object -Last 1).Trim()
    Copy-Item -LiteralPath (Join-Path $bin 'Cra.exe') -Destination $stage
    Get-ChildItem -LiteralPath $bin -Filter '*.dll' -File | Copy-Item -Destination $stage

    $native = Join-Path $bindings 'Native/x64'
    Get-ChildItem -LiteralPath $native -Filter '*.dll' -File | Copy-Item -Destination $stage
    $exe = Join-Path $stage 'Cra.exe'
    $manifest = Join-Path $bindings 'Native/WebView2.WinRT.manifest'
    $appManifest = Join-Path $work 'Cra.manifest'
    @'
<?xml version="1.0" encoding="utf-8"?>
<assembly manifestVersion="1.0" xmlns="urn:schemas-microsoft-com:asm.v1">
  <assemblyIdentity name="Cra.Windows" version="1.0.0.0" type="win32" processorArchitecture="amd64" />
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3">
    <security>
      <requestedPrivileges>
        <requestedExecutionLevel level="asInvoker" uiAccess="false" />
      </requestedPrivileges>
    </security>
  </trustInfo>
</assembly>
'@ | Set-Content -LiteralPath $appManifest -Encoding utf8
    & (Get-Command mt.exe).Source -nologo -manifest $appManifest $manifest "-outputresource:$exe;#1"
    Copy-CraSwiftRuntime $swiftc $exe $stage
    Copy-Item -LiteralPath (Join-Path $root 'LICENSE') -Destination (Join-Path $stage 'LICENSE.txt')
    Get-ChildItem -LiteralPath (Join-Path $root 'windows/Core') -Filter 'SWIFT*-LICENSE.txt' |
        Copy-Item -Destination $stage

    $output = [IO.Path]::GetFullPath($OutputDirectory)
    $null = New-Item -ItemType Directory -Path $output -Force
    Copy-Item -Path (Join-Path $stage '*') -Destination $output -Recurse -Force
    Write-Host "Built the native Swift WinUI app in $output."
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force
}
