#requires -Version 7.4
[CmdletBinding()]
param(
    [string] $OutputDirectory,
    [string] $FrameworkDirectory,
    [string] $TranslatorBuildDirectory
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-StrictMode -Version Latest
if (!$IsWindows) { throw 'The Carbon probe requires Windows x64.' }
$repo = Split-Path $PSScriptRoot -Parent
if (!$OutputDirectory) { $OutputDirectory = Join-Path $repo 'build/windows-carbon-probe' }
if (!$FrameworkDirectory) { $FrameworkDirectory = Join-Path $repo 'build/windows-frameworks/intermediate' }
if (!(Test-Path -LiteralPath (Join-Path $FrameworkDirectory 'AppKit.swiftmodule') -PathType Leaf)) {
    throw 'Point FrameworkDirectory at the real AppKit module built by windows/build.ps1.'
}
$output = [IO.Path]::GetFullPath($OutputDirectory)
$work = Join-Path $output 'intermediate'
$app = Join-Path $output 'app'
$null = New-Item -ItemType Directory -Path $work, $app -Force

if (!(Get-Command cl.exe -ErrorAction SilentlyContinue) -or !(Get-Command dumpbin.exe -ErrorAction SilentlyContinue)) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    if (!(Test-Path -LiteralPath $vswhere)) { throw 'Visual Studio x64 C++ build tools are required.' }
    $vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath |
        Select-Object -First 1
    if (!$vs) { throw 'Visual Studio x64 C++ build tools are required.' }
    Import-Module (Join-Path $vs 'Common7/Tools/Microsoft.VisualStudio.DevShell.dll')
    Enter-VsDevShell -VsInstallPath $vs -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64' | Out-Null
}

. (Join-Path $PSScriptRoot 'SwiftToolchain.ps1')
$swift = Find-CraSwiftCompiler
if (!$TranslatorBuildDirectory) { $TranslatorBuildDirectory = Join-Path $work 'translator' }
$translator = Build-CraTranslator $swift (Join-Path $PSScriptRoot 'Translator') $TranslatorBuildDirectory

$frameworks = Join-Path $PSScriptRoot 'Frameworks'
$module = Join-Path $frameworks 'Carbon'
$native = Join-Path $module 'Native'
$test = Join-Path $PSScriptRoot 'Tests/CarbonCompatibility'
$support = Join-Path $test 'Support'
$objects = foreach ($file in (Join-Path $native 'CarbonKeyboard.c'), (Join-Path $support 'CarbonProbe.c')) {
    $object = Join-Path $work ([IO.Path]::GetFileNameWithoutExtension($file) + '.obj')
    & (Get-Command cl.exe).Source /nologo /c /MD /O2 /std:c17 /utf-8 "/Fo$object" $file | Out-Host
    $object
}

$common = @('-target', 'x86_64-unknown-windows-msvc', '-swift-version', '5', '-I', $work, '-I', $native,
    '-I', [IO.Path]::GetFullPath($FrameworkDirectory), '-module-cache-path', (Join-Path $work 'module-cache'))
foreach ($path in 'WinHost', 'CoreGraphics/WindowsDrawing/include', 'AppKit/Drawing/include', 'UniformTypeIdentifiers/Native') {
    $common += '-I', (Join-Path $frameworks $path)
}
$carbon = Join-Path $work 'Carbon.obj'
& $swift @common -parse-as-library -static -emit-object -emit-module -module-name Carbon `
    -emit-module-path (Join-Path $work 'Carbon.swiftmodule') -o $carbon (Join-Path $module 'KeyboardLayout.swift')

$services = foreach ($name in 'KeyboardLayoutCharacters', 'GlobalHotkey') {
    $source = Join-Path $repo "Sources/Cra/Services/$name.swift"
    $generated = Join-Path $work "$name.windows.swift"
    & $translator --adapt-carbon-import $source $generated
    $generated
}
$core = Join-Path $repo 'Packages/CraCore/Sources/CraCore'
$compiled = Join-Path $work 'CarbonCompatibilityChecks.exe'
& $swift @common -I $support -parse-as-library -whole-module-optimization -emit-executable `
    -module-name CarbonCompatibilityChecks -o $compiled @services (Join-Path $core 'GlobalShortcut.swift') `
    (Join-Path $core 'KeyChord.swift') (Join-Path $test 'main.swift') $carbon @objects `
    -Xlinker user32.lib -Xlinker gdi32.lib
$executable = Join-Path $app 'CarbonCompatibilityChecks.exe'
Copy-Item -LiteralPath $compiled -Destination $executable -Force
Copy-CraSwiftRuntime $swift $executable $app
Write-Host "Built Windows keyboard layout and global hotkey checks in $app."
