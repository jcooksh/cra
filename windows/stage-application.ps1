#Requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $EngineDirectory,
    [Parameter(Mandatory)][string] $LauncherDirectory,
    [Parameter(Mandatory)][string] $ApplicationDirectory,
    [Parameter(Mandatory)][string] $OutputDirectory,
    [Parameter(Mandatory)][ValidatePattern('^[0-9]+\.[0-9]+\.[0-9]+$')][string] $Version
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
. (Join-Path $PSScriptRoot 'SwiftToolchain.ps1')
. (Join-Path $PSScriptRoot 'ChromiumRuntime.ps1')

$engine = (Get-Item -LiteralPath $EngineDirectory).FullName
$launcher = (Get-Item -LiteralPath $LauncherDirectory).FullName
$application = (Get-Item -LiteralPath $ApplicationDirectory).FullName
$destination = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
if (Test-Path -LiteralPath $destination) { throw 'Use a new staging directory for each application build.' }

# Windows resolves the host's private chrome_elf assembly before its entry point.
$manifest = Get-CraChromiumAssemblyManifest (Join-Path $engine 'chrome.exe')
$requiredEngineFiles = @('chrome.exe', 'chrome.dll', 'chrome_elf.dll', 'icudtl.dat',
    'chrome_100_percent.pak', 'resources.pak', 'locales/en-US.pak')
foreach ($file in $requiredEngineFiles) {
    if (!(Test-Path -LiteralPath (Join-Path $engine $file) -PathType Leaf)) {
        throw "The Chromium build is missing $file."
    }
}
$snapshots = @((Join-Path $engine 'v8_context_snapshot.bin'), (Join-Path $engine 'snapshot_blob.bin'))
if ((Test-Path -LiteralPath $snapshots -PathType Leaf) -notcontains $true) {
    throw 'The Chromium build is missing its V8 startup data.'
}
foreach ($file in 'Cra.exe', 'velopack_libc.dll', 'staging/CraPrepareSandboxStage.exe') {
    if (!(Test-Path -LiteralPath (Join-Path $launcher $file) -PathType Leaf)) {
        throw "The native Windows launcher is missing $file."
    }
}
$appDLL = Join-Path $application 'CraApp.dll'
if (!(Test-Path -LiteralPath $appDLL -PathType Leaf)) { throw 'The original Swift build is missing CraApp.dll.' }

$repo = Split-Path $PSScriptRoot -Parent
$swift = Find-CraSwiftCompiler
$parent = Split-Path $destination -Parent
$null = New-Item -ItemType Directory -Path $parent -Force
$stage = Join-Path $parent ('.cra-app-' + [guid]::NewGuid().ToString('D'))
$null = New-Item -ItemType Directory -Path $stage
try {
    Get-ChildItem -LiteralPath $launcher -File | Copy-Item -Destination $stage
    Copy-Item -LiteralPath $appDLL -Destination $stage
    Copy-Item -LiteralPath (Join-Path $engine 'chrome.exe') -Destination (Join-Path $stage 'CraHost.exe')
    Copy-Item -LiteralPath $manifest -Destination $stage
    Copy-Item -LiteralPath (Join-Path $repo 'LICENSE') -Destination (Join-Path $stage 'Cra-LICENSE.txt')

    # Native runtime resources from Chromium's chrome.release. Different GN
    # configurations can produce different graphics DLLs and V8 snapshots.
    $runtimeFiles = @('chrome.dll', 'chrome_elf.dll', 'chrome_child.dll', 'chrome_renderer.dll',
        'chrome_wer.dll', 'chrome_pwa_launcher.exe', 'chrome_proxy.exe', 'notification_helper.exe',
        'eventlog_provider.dll', 'icudtl.dat', 'resources.pak', 'chrome_100_percent.pak', 'chrome_200_percent.pak',
        'd3dcompiler_47.dll', 'dxcompiler.dll', 'libEGL.dll', 'libGLESv2.dll', 'vk_swiftshader.dll',
        'vk_swiftshader_icd.json', 'vulkan-1.dll', 'libLiteRtWebGpuAccelerator.dll', 'optimization_guide_internal.dll',
        'ffmpeg.dll', 'v8_context_snapshot.bin', 'snapshot_blob.bin')
    foreach ($file in $runtimeFiles) {
        $path = Join-Path $engine $file
        if (Test-Path -LiteralPath $path -PathType Leaf) { Copy-Item -LiteralPath $path -Destination $stage }
    }
    foreach ($name in 'locales', 'MEIPreload', 'IwaKeyDistribution', 'Extensions') {
        $directory = Join-Path $engine $name
        if (Test-Path -LiteralPath $directory -PathType Container) { Copy-Item -LiteralPath $directory -Destination $stage -Recurse }
    }
    foreach ($name in 'web', 'brand', 'blocklist', 'browsers', 'app-icons', 'licenses', 'fonts', 'live-folder-plugins') {
        $directory = Join-Path $repo "resources/$name"
        if (Test-Path -LiteralPath $directory -PathType Container) { Copy-Item -LiteralPath $directory -Destination $stage -Recurse }
    }

    # Shared Foundation bundle lookups use the executable's directory on Windows.
    $info = @"
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>dk.kildahl.cra</string>
    <key>CFBundleExecutable</key><string>CraHost.exe</string>
    <key>CFBundleName</key><string>Cra</string>
    <key>CFBundleShortVersionString</key><string>$Version</string>
    <key>CFBundleVersion</key><string>$Version</string>
</dict>
</plist>
"@
    Set-Content -LiteralPath (Join-Path $stage 'Info.plist') -Value $info -Encoding utf8NoBOM
    Copy-CraSwiftRuntime $swift (Join-Path $stage 'CraApp.dll') $stage
    $preparation = Start-Process -FilePath (Join-Path $launcher 'staging/CraPrepareSandboxStage.exe') `
        -ArgumentList ('"{0}"' -f $stage) -NoNewWindow -Wait -PassThru
    if ($preparation.ExitCode -ne 0) {
        throw "Could not set Chromium's staged sandbox permissions (Win32 $($preparation.ExitCode))."
    }
    [IO.Directory]::Move($stage, $destination)
} finally {
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
}

Write-Host "Staged Cra $Version at $destination."
