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

if (!(Get-Command cl.exe -ErrorAction SilentlyContinue) -or !(Get-Command dumpbin.exe -ErrorAction SilentlyContinue)) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    if (!(Test-Path -LiteralPath $vswhere)) { throw 'Visual Studio C++ Build Tools are required.' }
    $installation = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath |
        Select-Object -First 1
    if (!$installation) { throw 'Install the Visual Studio MSVC x64 build tools and Windows SDK.' }
    Import-Module (Join-Path $installation 'Common7/Tools/Microsoft.VisualStudio.DevShell.dll')
    Enter-VsDevShell -VsInstallPath $installation -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64'
}
$compiler = (Get-Command cl.exe).Source
$dumpbin = (Get-Command dumpbin.exe).Source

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

    $info = ((& $swift -print-target-info -target $target) -join [Environment]::NewLine) | ConvertFrom-Json
    $runtimeVersion = [regex]::Match($info.compilerVersion, 'Swift version (\d+\.\d+(?:\.\d+)?)').Groups[1].Value
    $swiftHome = Join-Path $env:LOCALAPPDATA 'Programs/Swift'
    $runtimeDirectories = @(
        Join-Path $swiftHome "Runtimes/$runtimeVersion/usr/bin"
        Join-Path $env:ProgramFiles 'Swift/runtime-development/usr/bin'
        $info.paths.runtimeLibraryPaths
        Split-Path $swift -Parent
        $env:PATH -split ';' | Where-Object { $_ -match '[\\/]Swift[\\/]' }
        if ($env:VCToolsRedistDir) {
            Get-ChildItem (Join-Path $env:VCToolsRedistDir 'x64') -Directory -ErrorAction SilentlyContinue |
                Where-Object Name -Like 'Microsoft.VC*.CRT' | ForEach-Object FullName
        }
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) } | Select-Object -Unique

    $pending = [Collections.Generic.Queue[string]]::new()
    $visited = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $pending.Enqueue($exe)
    while ($pending.Count -gt 0) {
        $binary = $pending.Dequeue()
        foreach ($line in (& $dumpbin /nologo /dependents $binary)) {
            if ($line -notmatch '^\s+([\w.+-]+\.dll)\s*$') { continue }
            $name = $Matches[1]
            if (!$visited.Add($name) -or $name -match '^(api-ms-|ext-ms-)') { continue }
            $staged = Join-Path $stage $name
            if (!(Test-Path -LiteralPath $staged)) {
                $runtime = $runtimeDirectories | ForEach-Object { Join-Path $_ $name } |
                    Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
                if ($runtime) {
                    Copy-Item -LiteralPath $runtime -Destination $staged
                } elseif (Test-Path -LiteralPath (Join-Path ([Environment]::SystemDirectory) $name)) {
                    continue
                } else {
                    throw "Could not find app-local runtime dependency $name."
                }
            }
            $pending.Enqueue($staged)
        }
    }

    $null = New-Item -ItemType Directory -Path $output -Force
    Get-ChildItem -LiteralPath $stage -File |
        Where-Object Extension -In '.dll', '.exe', '.txt' |
        Copy-Item -Destination $output -Force
    Write-Host "Built the native Swift Windows checkpoint in $output."
} finally {
    Remove-Item -LiteralPath $stage -Recurse -Force
}
