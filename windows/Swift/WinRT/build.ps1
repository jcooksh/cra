#requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $OutputDirectory,
    [string] $UpdateBaseUrl,
    [string] $UpdatePublicKey,
    [string] $UpdatePackageId
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-StrictMode -Version Latest

$windowsSwift = Split-Path $PSScriptRoot -Parent
$root = Split-Path (Split-Path $windowsSwift -Parent) -Parent
. (Join-Path $windowsSwift 'Toolchain.ps1')
Initialize-CraSwiftWindowsToolchain

$swift = (Get-Command swift.exe).Source
$swiftc = (Get-Command swiftc.exe).Source
$work = Join-Path $PSScriptRoot '.build/winui'
$bindings = Join-Path $work 'CraWinRTBindings'
$sources = Join-Path $work 'Sources/CraWinUI'
$stage = Join-Path ([IO.Path]::GetTempPath()) "cra-winui-stage-$([guid]::NewGuid().ToString('N'))"
$null = New-Item -ItemType Directory -Path $sources -Force
$lock = [IO.File]::Open((Join-Path $work 'build.lock'), [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)

function Copy-ChangedFile([string] $InputFile, [string] $DestinationFile) {
    if ((Test-Path -LiteralPath $DestinationFile -PathType Leaf) -and
        (Get-FileHash -LiteralPath $InputFile).Hash -eq (Get-FileHash -LiteralPath $DestinationFile).Hash) {
        return
    }
    $null = New-Item -ItemType Directory -Path (Split-Path $DestinationFile -Parent) -Force
    Copy-Item -LiteralPath $InputFile -Destination $DestinationFile -Force
    [IO.File]::SetLastWriteTimeUtc($DestinationFile, [DateTime]::UtcNow)
}

function Write-ChangedText([string] $Text, [string] $DestinationFile) {
    if (!(Test-Path -LiteralPath $DestinationFile -PathType Leaf) -or
        [IO.File]::ReadAllText($DestinationFile) -cne $Text) {
        [IO.File]::WriteAllText($DestinationFile, $Text)
    }
}

try {
    $null = New-Item -ItemType Directory -Path $stage
    # Stable paths let SwiftPM keep compiled projections while app sources change.
    $projectionInputs = 'generate.ps1', 'projections.json', 'WebView2.WinRT.manifest'
    $projectionStamp = ((& $swiftc --version) + @($projectionInputs | ForEach-Object {
        (Get-FileHash -LiteralPath (Join-Path $PSScriptRoot $_)).Hash
    })) -join [Environment]::NewLine
    $stampFile = Join-Path $work 'projection-stamp.txt'
    if (!(Test-Path -LiteralPath $stampFile) -or !(Test-Path -LiteralPath (Join-Path $bindings 'Package.swift')) -or
        [IO.File]::ReadAllText($stampFile) -cne $projectionStamp) {
        foreach ($generated in $bindings, (Join-Path $work '.build')) {
            if (Test-Path -LiteralPath $generated) { Remove-Item -LiteralPath $generated -Recurse -Force }
        }
        & (Join-Path $PSScriptRoot 'generate.ps1') -OutputDirectory $bindings -CacheDirectory (Join-Path $work 'NuGet')
        Write-ChangedText $projectionStamp $stampFile
    }

    # Compile existing CraCore sources directly into the Swift executable.
    $appFiles = @(Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'Sources') -Filter '*.swift' -File | ForEach-Object FullName)
    $appFiles += Join-Path $windowsSwift 'Sources/ModelSmoke.swift'
    $appFiles += @(Get-CraSwiftCoreSources $root)
    $sourceNames = @('RuntimeBuildConfiguration.swift', 'UpdateBuildConfiguration.swift')
    foreach ($file in $appFiles) {
        $name = Split-Path $file -Leaf
        $sourceNames += $name
        Copy-ChangedFile $file (Join-Path $sources $name)
    }
    Get-ChildItem -LiteralPath $sources -Filter '*.swift' -File | Where-Object Name -NotIn $sourceNames |
        Remove-Item -Force

    $updateHost = Join-Path $windowsSwift 'UpdateHost'
    $updateTarget = ''
    $updateDependency = ''
    $updateLinker = ''
    if (Test-Path -LiteralPath $updateHost -PathType Container) {
        $archive = Join-Path $work 'velopack.zip'
        $digest = '31de8f2cf05a47bd5328a9f98b0c41aec1582156f6075f1058b26941f7f17c20'
        $url = 'https://github.com/velopack/velopack/releases/download/1.2.161/velopack_libc_1.2.161.zip'
        if (!(Test-Path -LiteralPath $archive) -or
            (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $digest) {
            $download = Join-Path $stage 'velopack-download.zip'
            Invoke-WebRequest -Uri $url -OutFile $download -TimeoutSec 120
            if ((Get-FileHash -LiteralPath $download -Algorithm SHA256).Hash -ne $digest) {
                throw 'Velopack native library hash did not match.'
            }
            Move-Item -LiteralPath $download -Destination $archive -Force
        }
        $velopack = Join-Path $work 'Velopack'
        if (!(Test-Path -LiteralPath (Join-Path $velopack 'include/Velopack.h'))) {
            Expand-Archive -LiteralPath $archive -DestinationPath $velopack -Force
        }
        $hostSources = Join-Path $work 'Sources/CraUpdateHost'
        foreach ($header in 'module.modulemap', 'CraUpdateHost.h') {
            Copy-ChangedFile (Join-Path $updateHost "include/$header") (Join-Path $hostSources $header)
        }
        Get-ChildItem -LiteralPath $hostSources |
            Where-Object Name -NotIn @('module.modulemap', 'CraUpdateHost.h') | Remove-Item -Recurse -Force

        # Compile the Windows C++ adapter with the selected MSVC toolchain. Swift imports only its C header.
        $objectDirectory = Join-Path $work 'UpdaterObjects'
        $null = New-Item -ItemType Directory -Path $objectDirectory -Force
        $compiler = (Get-Command cl.exe).Source
        $librarian = (Get-Command lib.exe).Source
        $objects = foreach ($source in Get-ChildItem -LiteralPath $updateHost -Filter '*.cpp' -File) {
            $object = Join-Path $objectDirectory ($source.BaseName + '.obj')
            & $compiler /nologo /c /std:c++17 /EHsc /MD /O2 /utf-8 "/I$updateHost/include" "/I$velopack/include" "/Fo$object" $source.FullName |
                Out-Host
            $object
        }
        $nativeLibrary = Join-Path $objectDirectory 'CraUpdateNative.lib'
        & $librarian /nologo "/out:$nativeLibrary" @objects
        $import = (Join-Path $velopack 'lib/velopack_libc_win_x64_msvc.dll.lib').Replace('\', '/')
        $nativeLibrary = $nativeLibrary.Replace('\', '/')
        Copy-Item -LiteralPath (Join-Path $velopack 'lib/velopack_libc_win_x64_msvc.dll') -Destination (Join-Path $stage 'velopack_libc.dll')
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'VELOPACK-LICENSE.txt') -Destination $stage
        $updateDependency = '"CraUpdateHost",'
        $updateTarget = '.systemLibrary(name: "CraUpdateHost"),'
        $updateLinker = @"
                .linkedLibrary("bcrypt"),
                .linkedLibrary("winhttp"),
                .linkedLibrary("wintrust"),
                .unsafeFlags(["-Xlinker", "$nativeLibrary", "-Xlinker", "$import"]),
"@
    } elseif ($UpdateBaseUrl -or $UpdatePublicKey -or $UpdatePackageId) {
        throw 'An update-enabled build requires the native Velopack bridge.'
    }

    if ($UpdateBaseUrl -or $UpdatePublicKey -or $UpdatePackageId) {
        $uri = [uri] $UpdateBaseUrl
        if (!$uri.IsAbsoluteUri -or ($uri.Scheme -ne 'https' -and !($uri.IsLoopback -and $uri.Scheme -eq 'http')) -or
            $UpdatePublicKey -notmatch '^[A-Za-z0-9+/]+={0,2}$' -or $UpdatePackageId -notmatch '^[A-Za-z0-9.]+$') {
            throw 'Supply a trusted update URL, base64 P-256 public key, and Velopack package ID.'
        }
        $UpdateBaseUrl = $uri.AbsoluteUri.TrimEnd('/') + '/'
    }
    $baseLiteral = ConvertTo-Json -InputObject ([string] $UpdateBaseUrl) -Compress
    $keyLiteral = ConvertTo-Json -InputObject ([string] $UpdatePublicKey) -Compress
    $idLiteral = ConvertTo-Json -InputObject ([string] $UpdatePackageId) -Compress
    $configuration = @"
enum CraWindowsUpdateBuildConfiguration {
    static let baseURL: String = $baseLiteral
    static let publicKey: String = $keyLiteral
    static let packageID: String = $idLiteral
    static let channel: String = "win-x64"
}
"@
    Write-ChangedText $configuration (Join-Path $sources 'UpdateBuildConfiguration.swift')

    $pins = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'projections.json') | ConvertFrom-Json
    $runtime = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'runtime.json') | ConvertFrom-Json
    if ($runtime.version -cne $pins.windowsAppSdk -or
        $runtime.version -notmatch '^2\.\d+\.\d+$' -or
        $runtime.installer -notmatch '^https://aka\.ms/windowsappsdk/[0-9./-]+/windowsappruntimeinstall-x64\.exe$' -or
        $runtime.sha256 -cnotmatch '^[a-f0-9]{64}$' -or $runtime.size -le 0) {
        throw 'Pin the x64 Microsoft Windows App Runtime installer matching the projected SDK.'
    }
    $runtimeVersion = [version] ($runtime.version + '.0')
    $runtimeConfiguration = @"
enum CraWindowsRuntimeBuildConfiguration {
    static let version: UInt64 = ($($runtimeVersion.Major) << 48) | ($($runtimeVersion.Minor) << 32) | ($($runtimeVersion.Build) << 16)
    static let installer = "$($runtime.installer)"
    static let size: UInt64 = $($runtime.size)
    static let sha256 = "$($runtime.sha256)"
}
"@
    Write-ChangedText $runtimeConfiguration (Join-Path $sources 'RuntimeBuildConfiguration.swift')

    $manifest = @'
// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "CraWinUIApp",
    products: [.executable(name: "Cra", targets: ["CraWinUI"])],
    dependencies: [.package(path: "CraWinRTBindings")],
    targets: [
        /*UpdateTarget*/
        .executableTarget(
            name: "CraWinUI",
            dependencies: [
                /*UpdateDependency*/
                .product(name: "WindowsFoundation", package: "CraWinRTBindings"),
                .product(name: "UWP", package: "CraWinRTBindings"),
                .product(name: "WinAppSDK", package: "CraWinRTBindings"),
                .product(name: "WinUI", package: "CraWinRTBindings"),
                .product(name: "WebView2Core", package: "CraWinRTBindings")
            ],
            linkerSettings: [
                /*UpdateLinker*/
                .linkedLibrary("ole32"),
                .linkedLibrary("comdlg32"),
                .linkedLibrary("runtimeobject"),
                .linkedLibrary("user32"),
                .unsafeFlags(["-Xlinker", "/SUBSYSTEM:WINDOWS", "-Xlinker", "/ENTRY:mainCRTStartup"])
            ]
        )
    ],
    cxxLanguageStandard: .cxx17
)
'@
    $manifest = $manifest.Replace('/*UpdateTarget*/', $updateTarget).Replace('/*UpdateDependency*/', $updateDependency).Replace('/*UpdateLinker*/', $updateLinker)
    Write-ChangedText $manifest (Join-Path $work 'Package.swift')

    & $swift build --package-path $work --configuration release --product Cra --jobs 4
    $bin = (& $swift build --package-path $work --configuration release --show-bin-path | Select-Object -Last 1).Trim()
    Copy-Item -LiteralPath (Join-Path $bin 'Cra.exe') -Destination $stage
    Get-ChildItem -LiteralPath $bin -Filter '*.dll' -File | Copy-Item -Destination $stage

    $native = Join-Path $bindings 'Native/x64'
    Get-ChildItem -LiteralPath $native -Filter '*.dll' -File | Copy-Item -Destination $stage
    $packages = Join-Path $work 'NuGet/packages'
    $foundation = Join-Path $packages "Microsoft.WindowsAppSDK.Foundation.$($pins.windowsAppSdk)"
    $webView = Join-Path $packages "Microsoft.Web.WebView2.$($pins.webView2)"
    Copy-Item -LiteralPath (Join-Path $foundation 'license.txt') -Destination (Join-Path $stage 'WINDOWS-APP-SDK-LICENSE.txt')
    Copy-Item -LiteralPath (Join-Path $webView 'LICENSE.txt') -Destination (Join-Path $stage 'WEBVIEW2-LICENSE.txt')
    Copy-Item -LiteralPath (Join-Path $webView 'NOTICE.txt') -Destination (Join-Path $stage 'WEBVIEW2-NOTICE.txt')
    $exe = Join-Path $stage 'Cra.exe'
    $manifest = Join-Path $bindings 'Native/WebView2.WinRT.manifest'
    $appManifest = Join-Path $work 'Cra.manifest'
    @'
<?xml version="1.0" encoding="utf-8"?>
<assembly manifestVersion="1.0" xmlns="urn:schemas-microsoft-com:asm.v1">
  <assemblyIdentity name="Cra.Windows" version="1.0.0.0" type="win32" processorArchitecture="amd64" />
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1">
    <application>
      <supportedOS Id="{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}" />
    </application>
  </compatibility>
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3">
    <security>
      <requestedPrivileges>
        <requestedExecutionLevel level="asInvoker" uiAccess="false" />
      </requestedPrivileges>
    </security>
  </trustInfo>
</assembly>
'@ | Set-Content -LiteralPath $appManifest -Encoding utf8
    Copy-CraSwiftRuntime $swiftc $exe $stage
    & (Get-Command mt.exe).Source -nologo -manifest $appManifest $manifest "-outputresource:$exe;#1"
    Copy-Item -LiteralPath (Join-Path $root 'LICENSE') -Destination (Join-Path $stage 'LICENSE.txt')
    Get-ChildItem -LiteralPath (Join-Path $root 'windows/Core') -Filter 'SWIFT*-LICENSE.txt' |
        Copy-Item -Destination $stage

    $output = [IO.Path]::GetFullPath($OutputDirectory)
    $null = New-Item -ItemType Directory -Path $output -Force
    Copy-Item -Path (Join-Path $stage '*') -Destination $output -Recurse -Force
    Write-Host "Built the native Swift WinUI app in $output."
} finally {
    $lock.Dispose()
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
}
