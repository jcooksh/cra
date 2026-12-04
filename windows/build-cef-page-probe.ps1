#requires -Version 7.4
[CmdletBinding()]
param(
    [string] $OutputDirectory,
    [string] $SdkArchive,
    [string] $TranslatorBuildDirectory
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-StrictMode -Version Latest

if (!$IsWindows) { throw 'The CEF page probe requires Windows x64.' }
$repo = Split-Path $PSScriptRoot -Parent
if (!$OutputDirectory) { $OutputDirectory = Join-Path $repo 'build/windows-cef-probe' }
$output = [IO.Path]::GetFullPath($OutputDirectory)
$work = Join-Path $output 'intermediate'
$app = Join-Path $output 'app'
$cef = Join-Path $app 'cef'
$cefOptions = @{ OutputDirectory = $output }
if ($SdkArchive) { $cefOptions.SdkArchive = $SdkArchive }
if ($TranslatorBuildDirectory) { $cefOptions.TranslatorBuildDirectory = $TranslatorBuildDirectory }
& (Join-Path $PSScriptRoot 'build-cef-probe.ps1') @cefOptions

$nativeBuild = Join-Path $work 'native-build'
cmake.exe --build $nativeBuild --config Release --target CraCefPage --parallel 4
Copy-Item -LiteralPath (Join-Path $nativeBuild 'native/CraCefPage.dll') -Destination $cef -Force
Copy-Item -LiteralPath (Join-Path $cef 'CraCefFetch.exe') -Destination (Join-Path $cef 'CraCefPage.exe') -Force

$frameworkOutput = Join-Path $output 'page-frameworks'
& (Join-Path $PSScriptRoot 'build.ps1') -OutputDirectory $frameworkOutput
$frameworkWork = Join-Path $frameworkOutput 'intermediate'
$frameworks = Join-Path $PSScriptRoot 'Frameworks'
$fixture = Join-Path $PSScriptRoot 'Tests/CEFLinkSummary/Support'
$testSupport = Join-Path $PSScriptRoot 'Tests/FrameworkIntegration/Support'
$test = Join-Path $PSScriptRoot 'Tests/CEFBrowserLifecycle'
$pageWork = Join-Path $work 'cef-page'
$null = New-Item -ItemType Directory -Path $pageWork -Force

. (Join-Path $PSScriptRoot 'SwiftToolchain.ps1')
$swift = Find-CraSwiftCompiler
$cl = (Get-Command cl.exe).Source
$flags = @('-target', 'x86_64-unknown-windows-msvc', '-swift-version', '5',
    '-I', $pageWork, '-I', $frameworkWork, '-I', $fixture, '-I', $testSupport,
    '-I', (Join-Path $frameworks 'WinHost'), '-I', (Join-Path $frameworks 'AppKit/Drawing/include'),
    '-I', (Join-Path $frameworks 'CoreGraphics/WindowsDrawing/include'),
    '-module-cache-path', (Join-Path $pageWork 'module-cache'))

$fixtureObject = Join-Path $pageWork 'LoopbackFixture.obj'
& $cl /nologo /c /MD /O2 /EHsc /std:c++20 /utf-8 "/Fo$fixtureObject" (Join-Path $fixture 'LoopbackFixture.cpp')
$bridgeObject = Join-Path $pageWork 'CraCEF.obj'
$bridge = @('CraCEF.swift', 'CraBrowser.swift' | ForEach-Object { Join-Path $frameworks "CraCEF/$_" })
& $swift @flags -parse-as-library -static -whole-module-optimization -emit-object -emit-module -module-name CraCEF `
    -emit-module-path (Join-Path $pageWork 'CraCEF.swiftmodule') -o $bridgeObject @bridge

$sources = @(Get-Content -LiteralPath (Join-Path $test 'sources.txt') |
    ForEach-Object { (Get-Item -LiteralPath (Join-Path $repo $_)).FullName })
$sources += Join-Path $test 'main.swift'
$objects = @('CoreGraphics', 'AppKit', 'WinHost', 'WinDisplayLink', 'WinPaint',
    'CraGraphics', 'ControlDrawing', 'TestSupport' |
    ForEach-Object { Join-Path $frameworkWork "$_.obj" })
$link = @('user32', 'gdi32', 'gdiplus', 'msimg32', 'ole32', 'uuid', 'ws2_32' |
    ForEach-Object { '-Xlinker'; "$_.lib" })
$executable = Join-Path $app 'CraCefBrowserLifecycleTests.exe'
& $swift @flags -parse-as-library -whole-module-optimization -emit-executable -module-name CraCefBrowserLifecycleTests `
    -o $executable @sources $bridgeObject $fixtureObject @objects @link
Copy-CraSwiftRuntime $swift $executable $app
Write-Host "Built the original SparePages Windows CEF lifecycle test at $executable."
