#Requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $OutputDirectory,
    [string] $VelopackArchive
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'SwiftToolchain.ps1')
. (Join-Path $PSScriptRoot 'NativeUpdateHost.ps1')

$repo = Split-Path $PSScriptRoot -Parent
$output = [IO.Path]::GetFullPath($OutputDirectory)
$intermediate = Join-Path $output 'intermediate'
$app = Join-Path $output 'app'
$null = New-Item -ItemType Directory -Path $intermediate, $app -Force
$files = Join-Path $PSScriptRoot 'Frameworks/Darwin/SocketSupport'
$swift = Find-CraSwiftCompiler
$cl = (Get-Command cl.exe -ErrorAction Stop).Source
$updateHost = Build-CraNativeUpdateHost $intermediate $cl $VelopackArchive
$fileObject = Join-Path $intermediate 'Files.obj'
& $cl /nologo /c /MD /O2 /std:c17 "/Fo$fileObject" (Join-Path $files 'Files.c')
$socketObject = Join-Path $intermediate 'SocketSupport.obj'
& $cl /nologo /c /MD /O2 /std:c17 "/Fo$socketObject" (Join-Path $files 'SocketSupport.c')
$sandbox = Join-Path $PSScriptRoot 'Launcher/SandboxInstallAccess'
$sandboxObject = Join-Path $intermediate 'SandboxInstallAccess.obj'
& $cl /nologo /c /MD /O2 /std:c17 "/Fo$sandboxObject" (Join-Path $sandbox 'SandboxInstallAccess.c')
$stageTools = (New-Item -ItemType Directory -Path (Join-Path $app 'staging') -Force).FullName
$stageToolObject = Join-Path $intermediate 'PrepareSandboxStage.obj'
$stageTool = Join-Path $stageTools 'CraPrepareSandboxStage.exe'
& $cl /nologo /MD /O2 /std:c17 "/Fo$stageToolObject" "/Fe$stageTool" (Join-Path $sandbox 'PrepareSandboxStage.c') `
    $sandboxObject advapi32.lib

$winHost = Join-Path $PSScriptRoot 'Frameworks/WinHost'
$notifications = Join-Path $intermediate 'WinNotifications.obj'
& $cl /nologo /c /MD /O2 /EHsc /std:c++17 /utf-8 "/Fo$notifications" (Join-Path $winHost 'WinNotifications.cpp')
$objects = $updateHost.Objects
$exe = Join-Path $app 'Cra.exe'
$sources = @((Join-Path $PSScriptRoot 'Launcher/main.swift'),
    (Join-Path $PSScriptRoot 'Frameworks/Darwin/Files.swift'),
    (Join-Path $PSScriptRoot 'Frameworks/Darwin/Runtime.swift'),
    (Join-Path $PSScriptRoot 'Frameworks/AppSupport/WindowsLaunchArguments.swift'),
    (Join-Path $PSScriptRoot 'Frameworks/AppSupport/WindowsNotificationIdentity.swift'),
    (Join-Path $PSScriptRoot 'Frameworks/AppSupport/WindowsLaunchAtLogin.swift'),
    (Join-Path $PSScriptRoot 'Frameworks/AppSupport/WindowsApplicationRelaunch.swift'),
    (Join-Path $PSScriptRoot 'Frameworks/AppSupport/WindowsDataFolder.swift'),
    (Join-Path $repo 'Packages/CraCore/Sources/CraCore/DataFolderPath.swift'))
& $swift -target x86_64-unknown-windows-msvc -swift-version 5 -parse-as-library -whole-module-optimization `
    -module-cache-path (Join-Path $intermediate 'module-cache') -I $files -I $sandbox -I $winHost -I $updateHost.Include `
    -emit-executable -o $exe @sources $fileObject $socketObject $sandboxObject $notifications @objects -Xlinker $updateHost.Library -Xlinker user32.lib -Xlinker advapi32.lib `
    -Xlinker ole32.lib -Xlinker runtimeobject.lib -Xlinker bcrypt.lib -Xlinker winhttp.lib -Xlinker ws2_32.lib -Xlinker /SUBSYSTEM:WINDOWS -Xlinker /ENTRY:mainCRTStartup
Copy-Item -LiteralPath $updateHost.Runtime -Destination (Join-Path $app 'velopack_libc.dll') -Force
Copy-Item -LiteralPath $updateHost.License -Destination $app -Force
Copy-CraSwiftRuntime $swift $exe $app
Write-Host "Built the native Windows launcher at $exe."
