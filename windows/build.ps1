#requires -Version 7.4
[CmdletBinding()]
param(
    [string] $OutputDirectory,
    [switch] $CheckApplication,
    [switch] $IncludeTranslatedControls
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-StrictMode -Version Latest

$repo = Split-Path $PSScriptRoot -Parent
$frameworks = Join-Path $PSScriptRoot 'Frameworks'
$test = Join-Path $PSScriptRoot 'Tests/FrameworkIntegration'
$native = Join-Path $frameworks 'WinHost'
$drawing = Join-Path $frameworks 'SwiftUI/Drawing'
$controls = Join-Path $frameworks 'AppKit/Drawing'
$sockets = Join-Path $frameworks 'Darwin/SocketSupport'
$compression = Join-Path $frameworks 'FoundationSupport/Compression'
$support = Join-Path $test 'Support'
if ($CheckApplication -and $IncludeTranslatedControls) {
    throw 'The complete original-source audit and translated-control harness are separate builds.'
}
if (!$OutputDirectory) { $OutputDirectory = Join-Path $repo 'build/windows-frameworks' }
$output = [IO.Path]::GetFullPath($OutputDirectory)
$work = Join-Path $output 'intermediate'
$null = New-Item -ItemType Directory -Path $work -Force

if (!(Get-Command cl.exe -ErrorAction SilentlyContinue) -or !(Get-Command dumpbin.exe -ErrorAction SilentlyContinue)) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    if (!(Test-Path -LiteralPath $vswhere)) { throw 'Install the Visual Studio x64 C++ build tools and Windows SDK.' }
    $installation = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath |
        Select-Object -First 1
    if (!$installation) { throw 'Install the Visual Studio x64 C++ build tools and Windows SDK.' }
    Import-Module (Join-Path $installation 'Common7/Tools/Microsoft.VisualStudio.DevShell.dll')
    Enter-VsDevShell -VsInstallPath $installation -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64' | Out-Null
}

$swiftCommand = Get-Command swiftc.exe -ErrorAction SilentlyContinue
$swift = if ($swiftCommand) { $swiftCommand.Source }
if (!$swift) {
    $locations = @(
        (Join-Path $env:LOCALAPPDATA 'Programs/Swift/Toolchains/*/usr/bin/swiftc.exe')
        (Join-Path $env:ProgramFiles 'Swift/Toolchains/*/usr/bin/swiftc.exe')
    )
    $found = Get-Item -Path $locations -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1
    if (!$found) { throw 'Install the x64 Swift toolchain from https://www.swift.org/install/windows/.' }
    $swift = $found.FullName
}

$target = 'x86_64-unknown-windows-msvc'
$common = @('-target', $target, '-swift-version', '5', '-module-cache-path', (Join-Path $work 'module-cache'),
    '-I', $work, '-I', $native, '-I', $sockets, '-I', $compression,
    '-I', (Join-Path $drawing 'include'), '-I', (Join-Path $controls 'include'))
$cl = (Get-Command cl.exe).Source
$dumpbin = (Get-Command dumpbin.exe).Source
& $swift --version

function Get-SwiftSources([string] $Directory) {
    @(Get-ChildItem -LiteralPath $Directory -Filter '*.swift' -File -Recurse | Sort-Object FullName | ForEach-Object FullName)
}

function Build-Framework([string] $Name) {
    $sources = @(Get-SwiftSources (Join-Path $frameworks $Name))
    if (!$sources) { throw "No sources for $Name." }
    Write-Host "Compiling $Name compatibility module."
    & $swift @common -parse-as-library -static -whole-module-optimization -emit-object -emit-module -module-name $Name `
        -emit-module-path (Join-Path $work "$Name.swiftmodule") -o (Join-Path $work "$Name.obj") @sources
}

function Copy-SwiftRuntime([string] $Executable, [string] $Destination) {
    $info = ((& $swift -print-target-info -target $target) -join [Environment]::NewLine) | ConvertFrom-Json
    $version = [regex]::Match($info.compilerVersion, 'Swift version (\d+\.\d+(?:\.\d+)?)').Groups[1].Value
    $directories = @(
        (Join-Path $env:LOCALAPPDATA "Programs/Swift/Runtimes/$version/usr/bin")
        (Join-Path $env:ProgramFiles "Swift/Runtimes/$version/usr/bin")
        (Join-Path $env:ProgramFiles 'Swift/runtime-development/usr/bin')
        $info.paths.runtimeLibraryPaths
        (Split-Path $swift -Parent)
        $env:PATH -split ';' | Where-Object { $_ -match '[\\/]Swift[\\/]' }
        if ($env:VCToolsRedistDir) {
            Get-ChildItem (Join-Path $env:VCToolsRedistDir 'x64') -Directory -ErrorAction SilentlyContinue |
                Where-Object Name -Like 'Microsoft.VC*.CRT' | ForEach-Object FullName
        }
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) } | Select-Object -Unique
    $pending = [Collections.Generic.Queue[string]]::new()
    $visited = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $pending.Enqueue($Executable)
    while ($pending.Count -gt 0) {
        $binary = $pending.Dequeue()
        foreach ($line in (& $dumpbin /nologo /dependents $binary)) {
            if ($line -notmatch '^\s+([\w.+-]+\.dll)\s*$') { continue }
            $name = $Matches[1]
            if (!$visited.Add($name) -or $name -match '^(api-ms-|ext-ms-)') { continue }
            $source = $directories | ForEach-Object { Join-Path $_ $name } |
                Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
            if ($source) {
                $destinationFile = Join-Path $Destination $name
                Copy-Item -LiteralPath $source -Destination $destinationFile -Force
                $pending.Enqueue($destinationFile)
            } elseif (!(Test-Path -LiteralPath (Join-Path ([Environment]::SystemDirectory) $name))) {
                throw "Could not find runtime dependency $name."
            }
        }
    }
}

Build-Framework 'CoreFoundation'
Build-Framework 'CoreGraphics'
Build-Framework 'Darwin'
Build-Framework 'AppKit'
Build-Framework 'SwiftUI'
$foundationSupport = @(Get-SwiftSources (Join-Path $frameworks 'FoundationSupport'))

if ($CheckApplication) {
    # Build the real CraCore module then typecheck the complete browser target,
    # even if CraCore has errors. No test harness or fabricated modules enter this check.
    $PSNativeCommandUseErrorActionPreference = $false
    $audit = Join-Path $work 'application-audit'
    $null = New-Item -ItemType Directory -Path $audit -Force
    $core = Get-SwiftSources (Join-Path $repo 'Packages/CraCore/Sources/CraCore')
    $app = Get-SwiftSources (Join-Path $repo 'Sources/Cra')
    $coreList = Join-Path $audit 'core-sources.rsp'
    $appList = Join-Path $audit 'app-sources.rsp'
    ($core + $foundationSupport) | ForEach-Object { '"{0}"' -f $_ } | Set-Content -LiteralPath $coreList -Encoding utf8
    $app | ForEach-Object { '"{0}"' -f $_ } | Set-Content -LiteralPath $appList -Encoding utf8
    Write-Host "Checking the original CraCore module ($($core.Count) Swift files)."
    & $swift @common -parse-as-library -emit-module -module-name CraCore `
        -emit-module-path (Join-Path $audit 'CraCore.swiftmodule') "@$coreList"
    $coreStatus = $LASTEXITCODE
    Write-Host "Checking the original Cra application ($($app.Count) Swift files)."
    & $swift @common -I $audit -typecheck -module-name Cra "@$appList"
    $appStatus = $LASTEXITCODE
    if ($coreStatus -ne 0 -or $appStatus -ne 0) {
        throw "Original application check failed (CraCore $coreStatus, Cra $appStatus)."
    }
    return
}

$zlibArchive = Join-Path $work 'zlib-1.4.tar.gz'
$zlibHash = '02dd159783677a749c04adbdd02b55b8a2bcc7e054f51b76b549199a916ad584'
if (!(Test-Path -LiteralPath $zlibArchive) -or (Get-FileHash -LiteralPath $zlibArchive).Hash -ne $zlibHash) {
    $download = Join-Path $work "zlib-$([guid]::NewGuid()).tar.gz"
    try {
        Invoke-WebRequest -Uri 'https://zlib.net/fossils/zlib-1.4.tar.gz' -OutFile $download -TimeoutSec 60
        if ((Get-FileHash -LiteralPath $download).Hash -ne $zlibHash) {
            throw 'The downloaded zlib source did not match its pinned SHA-256.'
        }
        Move-Item -LiteralPath $download -Destination $zlibArchive -Force
    } finally {
        if (Test-Path -LiteralPath $download) { Remove-Item -LiteralPath $download -Force }
    }
}
$zlib = Join-Path $work 'zlib-1.4'
if (!(Test-Path -LiteralPath (Join-Path $zlib 'LICENSE'))) {
    tar.exe -xzf $zlibArchive -C $work
}

$nativeSources = @(
    @{ Directory = $native; File = 'WinHost.c'; Standard = '/std:c17' }
    @{ Directory = $native; File = 'WinPaint.cpp'; Standard = '/std:c++17' }
    @{ Directory = $drawing; File = 'CraDrawing.cpp'; Standard = '/std:c++17' }
    @{ Directory = $controls; File = 'ControlDrawing.cpp'; Standard = '/std:c++17' }
    @{ Directory = $sockets; File = 'SocketSupport.c'; Standard = '/std:c17' }
    @{ Directory = $sockets; File = 'Files.c'; Standard = '/std:c17' }
    @{ Directory = $compression; File = 'RawDeflate.c'; Standard = '/std:c17' }
    @{ Directory = $support; File = 'TestSupport.c'; Standard = '/std:c17' }
)
$nativeSources += @('adler32.c', 'crc32.c', 'deflate.c', 'inffast.c', 'inflate.c', 'inftrees.c', 'trees.c', 'zutil.c' |
    ForEach-Object { @{ Directory = $zlib; File = $_; Standard = '/std:c17' } })
$objects = $nativeSources | ForEach-Object {
    $source = Join-Path $_.Directory $_.File
    $object = Join-Path $work ([IO.Path]::GetFileNameWithoutExtension($_.File) + '.obj')
    $standard = $_.Standard
    & $cl /nologo /c /MD /O2 /utf-8 $standard "/I$native" "/I$drawing/include" "/I$zlib" "/Fo$object" $source | Out-Host
    $object
}

$sourcePaths = @(
    Get-Content -LiteralPath (Join-Path $test 'core-sources.txt')
    'Sources/Cra/UI/DevToolsResizeHandle.swift'
    'Sources/Cra/UI/TooltipCover.swift'
    'Sources/Cra/UI/BrandMark.swift'
    'Sources/Cra/UI/SplitView/SplitDraggerHandleView.swift'
    'Sources/Cra/UI/Windows/SidebarWheel.swift'
)
$sources = @($sourcePaths | ForEach-Object { (Get-Item -LiteralPath (Join-Path $repo $_)).FullName })
$sources += $foundationSupport
$sources += Join-Path $test 'CompressionChecks.swift'
$sources += Join-Path $test 'main.swift'
$frameworkObjects = @('CoreGraphics', 'CoreFoundation', 'Darwin', 'AppKit', 'SwiftUI' | ForEach-Object { Join-Path $work "$_.obj" })
$system = @('user32', 'gdi32', 'gdiplus', 'windowscodecs', 'msimg32', 'ole32', 'uuid', 'ntdll', 'ws2_32' |
    ForEach-Object { '-Xlinker'; "$_.lib" })

$appOutput = Join-Path $output 'app'
$null = New-Item -ItemType Directory -Path $appOutput -Force
$executable = Join-Path $appOutput 'CraFrameworkTests.exe'
$builtExecutable = Join-Path $work 'CraFrameworkTests.exe'
& $swift @common -I $support -whole-module-optimization -emit-executable -module-name CraFrameworkTests -o $builtExecutable `
    @sources @objects @frameworkObjects @system
Copy-Item -LiteralPath $builtExecutable -Destination $executable -Force

$brand = Join-Path $appOutput 'brand'
$null = New-Item -ItemType Directory -Path $brand -Force
foreach ($name in 'cra-mark@2x.png', 'cra-mark-mono.png') {
    Copy-Item -LiteralPath (Join-Path $repo "resources/brand/$name") -Destination $brand -Force
}
Copy-Item -LiteralPath (Join-Path $zlib 'LICENSE') -Destination (Join-Path $appOutput 'ZLIB-LICENSE.txt') -Force
Copy-SwiftRuntime $executable $appOutput
Write-Host "Built $executable from $($sourcePaths.Count) original Cra Swift files."

if ($IncludeTranslatedControls) {
    $swiftPackage = Join-Path (Split-Path $swift -Parent) 'swift.exe'
    $translator = Join-Path $PSScriptRoot 'Translator'
    $translatorBuild = @('--package-path', $translator, '--scratch-path', (Join-Path $work 'translator'))
    & $swiftPackage build @translatorBuild --jobs 4
    $translatorBin = (& $swiftPackage build @translatorBuild --show-bin-path | Select-Object -Last 1).Trim()
    $original = Join-Path $repo 'Sources/Cra/UI/SplitView/InfoBarStrip.swift'
    $generated = Join-Path $work 'InfoBarStrip.windows.swift'
    & (Join-Path $translatorBin 'translate-button-actions.exe') $original $generated
    $infoBarSources = @(
        (Join-Path $repo 'Packages/CraCore/Sources/CraCore/PageInfoBar.swift')
        (Join-Path $test 'InfoBarChecks.swift')
        (Join-Path $PSScriptRoot 'Tests/InfoBarInteraction/main.swift')
        $generated
    )
    $infoBarTest = Join-Path $appOutput 'CraInfoBarTests.exe'
    $builtInfoBarTest = Join-Path $work 'CraInfoBarTests.exe'
    & $swift @common -I $support -whole-module-optimization -emit-executable -module-name CraInfoBarTests -o $builtInfoBarTest `
        @infoBarSources @objects @frameworkObjects @system
    Copy-Item -LiteralPath $builtInfoBarTest -Destination $infoBarTest -Force
    Copy-SwiftRuntime $infoBarTest $appOutput
    Write-Host "Built $infoBarTest with the generated typed button actions."
}
