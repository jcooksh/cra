#Requires -Version 7.4
<#
.SYNOPSIS
Builds the production Windows launcher and a component CraApp.dll using Cra's
original Windows startup, AppKit, CraCEF and quit integration.
Stage build/component with build/launcher/app and a matching patched Chromium
engine using windows/stage-application.ps1. Then run this test folder's run.ps1.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $OutputDirectory,
    [string] $SourceRoot = (Join-Path $PSScriptRoot '../../..'),
    [string] $VelopackArchive,
    [ValidatePattern('^[0-9a-f]{40}$')][string] $SourceCommit,
    [string] $TranslatorExecutable,
    [switch] $CheckPreferences,
    [switch] $CheckWindowlessPageWatch,
    [switch] $CheckPageBackground,
    [switch] $CheckMediaSession
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$source = (Get-Item -LiteralPath $SourceRoot).FullName
$windows = Join-Path $source 'windows'
$frameworks = Join-Path $windows 'Frameworks'
if (!$SourceCommit) { $SourceCommit = (& git -C $source rev-parse --verify HEAD).Trim() }
$work = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
if (Test-Path -LiteralPath $work) { throw 'Choose an unused component build directory.' }
$null = New-Item -ItemType Directory -Path $work

if (!(Get-Command cl.exe -ErrorAction SilentlyContinue)) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    $vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath |
        Select-Object -First 1
    if (!$vs) { throw 'The Windows x64 Visual Studio tools are required.' }
    Import-Module (Join-Path $vs 'Common7/Tools/Microsoft.VisualStudio.DevShell.dll')
    Enter-VsDevShell -VsInstallPath $vs -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64' | Out-Null
}
. (Join-Path $windows 'SwiftToolchain.ps1')
$swift = Find-CraSwiftCompiler
$launcher = Join-Path $work 'launcher'
& (Join-Path $windows 'build-launcher.ps1') -OutputDirectory $launcher -VelopackArchive $VelopackArchive

$native = Join-Path $frameworks 'WinHost'
$drawing = Join-Path $frameworks 'SwiftUI/Drawing'
$flags = @('-target', 'x86_64-unknown-windows-msvc', '-swift-version', '5', '-module-cache-path', (Join-Path $work 'module-cache'), '-I', $work)
foreach ($include in 'WinHost', 'Darwin/SocketSupport', 'SwiftUI/Drawing/include', 'CoreGraphics/WindowsDrawing/include',
         'AppKit/Drawing/include', 'FoundationSupport/LocaleSupport', 'UniformTypeIdentifiers/Native', 'CraCEF/Transport/include', 'CraCEF/HostedStartup') {
    $flags += '-I', (Join-Path $frameworks $include)
}
$modules = @('CoreFoundation', 'CoreGraphics', 'UniformTypeIdentifiers', 'AppKit', 'CraCEF')
if ($CheckPageBackground) { $modules += 'ImageIO' }
$objects = @(foreach ($module in $modules) {
    $files = @(Get-ChildItem -LiteralPath (Join-Path $frameworks $module) -Recurse -Filter '*.swift' -File |
        Sort-Object FullName | ForEach-Object FullName)
    $obj = Join-Path $work "$module.obj"
    & $swift @flags -parse-as-library -static -whole-module-optimization -emit-object -emit-module -module-name $module `
        -emit-module-path (Join-Path $work "$module.swiftmodule") -o $obj @files | Out-Host
    $obj
})
$nativeInputs = @(
    'WinHost/WinHost.c', 'WinHost/WinSaveDialog.c', 'WinHost/WinDisplayLink.c', 'WinHost/WinWorkspace.cpp', 'WinHost/WinStatusItem.c',
    'WinHost/WinAppearance.cpp', 'WinHost/WinHaptics.cpp', 'WinHost/WinPaint.cpp', 'WinHost/WinAccessibility.cpp', 'WinHost/WinDragDrop.cpp', 'SwiftUI/Drawing/CraDrawing.cpp',
    'CoreGraphics/WindowsDrawing/CraGraphics.cpp', 'AppKit/Drawing/ControlDrawing.cpp', 'FoundationSupport/LocaleSupport/LocaleSupport.cpp',
    'UniformTypeIdentifiers/Native/FileAssociations.c', 'Darwin/SocketSupport/Files.c', 'Darwin/SocketSupport/SocketSupport.c',
    'CraCEF/Transport/CraCefTransport.cpp'
)
if (Test-Path -LiteralPath (Join-Path $native 'WinDefaultBrowser.c')) { $nativeInputs += 'WinHost/WinDefaultBrowser.c' }
$objects += @(foreach ($inputFile in $nativeInputs) {
    $name = [IO.Path]::GetFileNameWithoutExtension($inputFile)
    $obj = Join-Path $work "$name.obj"
    $language = @(if ($inputFile.EndsWith('.cpp')) { '/std:c++17'; '/EHsc' } else { '/std:c17' })
    & cl.exe /nologo /c /MD /O2 /utf-8 @language "/I$native" "/I$drawing/include" "/Fo$obj" (Join-Path $frameworks $inputFile) | Out-Host
    $obj
})
if (!$TranslatorExecutable) {
    $TranslatorExecutable = Build-CraTranslator $swift (Join-Path $source 'windows/Translator') (Join-Path $work 'translator-build')
}
$locale = Join-Path $work 'ChromiumLocale.windows.swift'
& $TranslatorExecutable (Join-Path $source 'Packages/CraCore/Sources/CraCore/ChromiumLocale.swift') $locale
# Compile the original extension menu projection and closure-backed NSMenuItem.
$menuSource = Get-Content -LiteralPath (Join-Path $source 'Sources/Cra/UI/ExtensionsMenu.swift') -Raw
$ownItems = [regex]::Match($menuSource, '(?ms)^    static func ownMenuItems\(.*?^    \}').Value
$actionSource = Get-Content -LiteralPath (Join-Path $source 'Sources/Cra/UI/SiteControlCenterMenu.swift') -Raw
$blockMenuItem = [regex]::Match($actionSource, '(?ms)^final class BlockMenuItem: NSMenuItem \{.*?^\}').Value
if (!$ownItems -or !$blockMenuItem) { throw 'Missing original extension menu dependencies.' }
$menuInput = Join-Path $work 'ExtensionActionSource.swift'
$menuOutput = Join-Path $work 'ExtensionActionSource.windows.swift'
@('import AppKit', 'import CraCEF', '@MainActor enum ExtensionsMenu {', $ownItems, '}', $blockMenuItem) |
    Set-Content -LiteralPath $menuInput -Encoding utf8NoBOM
& $TranslatorExecutable --prepare-application $menuInput $menuOutput
$inputs = @((Join-Path $PSScriptRoot 'main.swift'), (Join-Path $PSScriptRoot 'AdoptionProof.swift'),
    (Join-Path $PSScriptRoot 'PopupSiteProof.swift'),
    (Join-Path $PSScriptRoot 'VideoPictureInPictureProof.swift'),
    (Join-Path $PSScriptRoot 'ExtensionSettingsProof.swift'), $locale, $menuOutput)
$inputs += 'windows/Frameworks/AppSupport/WindowsBrowserEntry.swift', 'windows/Frameworks/AppSupport/WindowsLaunchArguments.swift',
    'Sources/Cra/Services/ChromiumQuitCancel.swift', 'Packages/CraCore/Sources/CraCore/DataFolderPath.swift',
    'windows/Frameworks/AppSupport/WindowsDataFolder.swift',
    'Sources/Cra/App/EngineFramework.swift', 'windows/Frameworks/FoundationSupport/Compatibility.swift',
    'Packages/CraCore/Sources/CraCore/EngineVersion.swift', 'Packages/CraCore/Sources/CraCore/PageTranslation.swift',
    'Packages/CraCore/Sources/CraCore/LinkMenu.swift', 'Packages/CraCore/Sources/CraCore/PageMenuLabels.swift',
    'Packages/CraCore/Sources/CraCore/PageZoomSteps.swift', 'Packages/CraCore/Sources/CraCore/GmailPreview.swift',
    'windows/Frameworks/Darwin/Files.swift', 'windows/Frameworks/Darwin/Runtime.swift' | ForEach-Object { Join-Path $source $_ }
$pointer = Join-Path $source 'windows/Frameworks/AppSupport/WindowsHostedPointer.swift'
if (Test-Path -LiteralPath $pointer) { $inputs += $pointer }
if ($CheckPreferences) {
    $flags += '-D', 'CRA_VERIFY_HOSTED_PREFERENCES'
    $inputs += 'Packages/CraCore/Sources/CraCore/SpellCheck.swift', 'Packages/CraCore/Sources/CraCore/SecureDNS.swift',
        'Sources/Cra/Services/SecureDNSSetting.swift' | ForEach-Object { Join-Path $source $_ }
}
if ($CheckPageBackground -or $CheckWindowlessPageWatch) {
    $inputs += Join-Path $source 'Packages/CraCore/Sources/CraCore/SpaceTheme.swift'
}
if ($CheckPageBackground) {
    $flags += '-D', 'CRA_VERIFY_PAGE_BACKGROUND'
    $inputs += Join-Path $PSScriptRoot 'PageBackgroundProof.swift'
    $inputs += 'Sources/Cra/Services/ToolbarSampler.swift',
        'Packages/CraCore/Sources/CraCore/ToolbarColor.swift' | ForEach-Object { Join-Path $source $_ }
}
if ($CheckMediaSession) {
    $flags += '-D', 'CRA_VERIFY_MEDIA_SESSION'
    $inputs += (Join-Path $PSScriptRoot 'MediaSessionProof.swift'),
        (Join-Path $source 'Packages/CraCore/Sources/CraCore/PlayerCardSession.swift')
}
if ($CheckWindowlessPageWatch) {
    $flags += '-D', 'CRA_VERIFY_WINDOWLESS_PAGE_WATCH'
    $inputs += Join-Path $PSScriptRoot 'WindowlessPageWatchProof.swift'
    $core = Join-Path $source 'Packages/CraCore/Sources/CraCore'
    $inputs += 'AskOnPage', 'AskOnPageContent', 'AskOnPagePrompt', 'DateComparison', 'LinkSummary', 'LinkSummaryCard',
        'PageWatch', 'PageWatchAmount', 'PageWatchCondition', 'PageWatchContent', 'PageWatchDiff', 'PageWatchJudging',
        'PageWatchPolicy', 'PageWatchPrompt', 'PageWatchStructured', 'PageWatches', 'TidyTabs' |
        ForEach-Object { Join-Path $core "$_.swift" }
    $inputs += 'Scheduler.swift', 'PageWatchPage.swift' | ForEach-Object { Join-Path $source "Sources/Cra/Services/$_" }
    # Compile the original declarations needed outside their large app files.
    $extract = Join-Path $work 'PageWatchDependencies.swift'
    $linkRouting = Get-Content -LiteralPath (Join-Path $core 'LinkRouting.swift') -Raw
    $siteKey = [regex]::Match($linkRouting, '(?ms)^public enum SiteKey \{.*?^\}').Value
    if (!$siteKey) { throw 'Missing original PageWatch dependency SiteKey.' }
    $limit = Select-String -LiteralPath (Join-Path $source 'Sources/Cra/Services/LiveCalendarClient.swift') -Pattern '^    static let runWhileLoadingAfter: TimeInterval = [0-9.]+$'
    if ($limit.Count -ne 1) { throw 'Missing the original HiddenPage load limit.' }
    (@('import Foundation') + @($siteKey) + @('enum HiddenPage {', $limit.Line, '}')) |
        Set-Content -LiteralPath $extract -Encoding utf8NoBOM
    $inputs += $extract
}
$libs = 'user32', 'gdi32', 'gdiplus', 'windowscodecs', 'msimg32', 'ole32', 'uuid', 'ntdll', 'ws2_32', 'shell32',
    'icu', 'bcrypt', 'runtimeobject', 'advapi32', 'comctl32' | ForEach-Object { '-Xlinker'; "$_.lib" }
$app = (New-Item -ItemType Directory -Path (Join-Path $work 'component')).FullName
$dll = Join-Path $app 'CraApp.dll'
& $swift @flags -parse-as-library -whole-module-optimization -emit-library -module-name CraHostedChromiumComponent -o $dll `
    @inputs @objects @libs -Xlinker /EXPORT:CraStartWindowsBrowser
$exports = & dumpbin.exe /nologo /exports $dll
if (!($exports -match '\sCraStartWindowsBrowser\s*$')) { throw 'The component lacks the production startup export.' }
Set-Content -LiteralPath (Join-Path $work 'source-commit.txt') -Value $SourceCommit
Write-Host "Built Cra's production entry, launcher and Swift bridge for the hosted Chromium component test in $work."
