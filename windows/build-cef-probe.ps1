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

if (!$IsWindows) { throw 'The CEF probe is built with Windows x64 MSVC.' }
$repo = Split-Path $PSScriptRoot -Parent
if (!$OutputDirectory) { $OutputDirectory = Join-Path $repo 'build/windows-cef-probe' }
$output = [IO.Path]::GetFullPath($OutputDirectory)
$work = Join-Path $output 'intermediate'
$null = New-Item -ItemType Directory -Path $work -Force

$vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
$vs = if (Test-Path -LiteralPath $vswhere) {
    & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath |
        Select-Object -First 1
}
if (!(Get-Command cl.exe -ErrorAction SilentlyContinue) -or !(Get-Command dumpbin.exe -ErrorAction SilentlyContinue)) {
    if (!$vs) { throw 'Install the Visual Studio x64 C++ build tools and Windows SDK.' }
    Import-Module (Join-Path $vs 'Common7/Tools/Microsoft.VisualStudio.DevShell.dll')
    Enter-VsDevShell -VsInstallPath $vs -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64' | Out-Null
}
$cmake = Get-Command cmake.exe -ErrorAction SilentlyContinue
if (!$cmake) { throw 'CMake 3.21 or later is required to build the CEF probe.' }
$generator = @('-G', 'NMake Makefiles')
$ninja = Get-Command ninja.exe -ErrorAction SilentlyContinue
if ($ninja) {
    $generator = @('-G', 'Ninja', "-DCMAKE_MAKE_PROGRAM=$($ninja.Source)")
} elseif ($vs) {
    $bundledNinja = Join-Path $vs 'Common7/IDE/CommonExtensions/Microsoft/CMake/Ninja/ninja.exe'
    if (Test-Path -LiteralPath $bundledNinja -PathType Leaf) {
        $generator = @('-G', 'Ninja', "-DCMAKE_MAKE_PROGRAM=$bundledNinja")
    }
}

$archiveName = 'cef_binary_156.0.30+g6028375+chromium-156.0.8078.96_windows64_minimal.tar.bz2'
$digest = '74fd321975e99703acd8fc7e3c1b0859292f61b388f4052a0cd7ef1fb3b29f6e'
if (!$SdkArchive) {
    $SdkArchive = Join-Path $work $archiveName
    if (!(Test-Path -LiteralPath $SdkArchive -PathType Leaf) -or
        (Get-FileHash -LiteralPath $SdkArchive -Algorithm SHA256).Hash -ne $digest) {
        $download = Join-Path $work "cef-download-$([guid]::NewGuid()).tar.bz2"
        try {
            Invoke-WebRequest -Uri "https://cef-builds.spotifycdn.com/$archiveName" -OutFile $download -TimeoutSec 300
            if ((Get-FileHash -LiteralPath $download -Algorithm SHA256).Hash -ne $digest) {
                throw 'The CEF download did not match the pinned SHA-256.'
            }
            Move-Item -LiteralPath $download -Destination $SdkArchive -Force
        } finally {
            if (Test-Path -LiteralPath $download) { Remove-Item -LiteralPath $download -Force }
        }
    }
}
$SdkArchive = (Resolve-Path -LiteralPath $SdkArchive).Path
if ((Get-FileHash -LiteralPath $SdkArchive -Algorithm SHA256).Hash -ne $digest) {
    throw 'The CEF SDK did not match the pinned SHA-256.'
}
$sdk = Join-Path $work 'cef-156.0.30'
$ready = Join-Path $sdk '.archive-sha256'
if (!(Test-Path -LiteralPath $ready -PathType Leaf) -or (Get-Content -LiteralPath $ready -Raw).Trim() -ne $digest) {
    $null = New-Item -ItemType Directory -Path $sdk -Force
    tar.exe -xjf $SdkArchive -C $sdk --strip-components 1
    Set-Content -LiteralPath $ready -Value $digest -Encoding utf8
}

$source = Join-Path $PSScriptRoot 'Frameworks/CraCEF/Native'
$build = Join-Path $work 'native-build'
& $cmake.Source @generator -S $source -B $build -DCMAKE_BUILD_TYPE=Release "-DCEF_ROOT=$sdk" -DPROJECT_ARCH=x86_64
& $cmake.Source --build $build --config Release --target CraCefFetch --parallel 4

$app = Join-Path $output 'app'
$cef = Join-Path $app 'cef'
$null = New-Item -ItemType Directory -Path $cef -Force
$runtime = Join-Path $sdk 'Release'
Get-ChildItem -LiteralPath $runtime -File |
    Where-Object { $_.Extension -notin '.exe', '.lib', '.pdb', '.exp' } |
    Copy-Item -Destination $cef -Force
Get-ChildItem -LiteralPath (Join-Path $sdk 'Resources') |
    Copy-Item -Destination $cef -Recurse -Force
Copy-Item -LiteralPath (Join-Path $runtime 'bootstrapc.exe') -Destination (Join-Path $cef 'CraCefFetch.exe') -Force
$client = Join-Path $cef 'CraCefFetch.dll'
Copy-Item -LiteralPath (Join-Path $build 'native/CraCefFetch.dll') -Destination $client -Force
Copy-Item -LiteralPath (Join-Path $sdk 'LICENSE.txt'), (Join-Path $sdk 'CREDITS.html') -Destination $cef -Force
# CEF's less-privileged AppContainer subprocesses need read/execute access to this bundle.
icacls.exe $cef /grant '*S-1-15-2-2:(OI)(CI)(RX)' | Out-Host

. (Join-Path $PSScriptRoot 'SwiftToolchain.ps1')
$swift = Find-CraSwiftCompiler
if (!$TranslatorBuildDirectory) { $TranslatorBuildDirectory = Join-Path $work 'translator' }
$translator = Build-CraTranslator $swift (Join-Path $PSScriptRoot 'Translator') $TranslatorBuildDirectory
$test = Join-Path $PSScriptRoot 'Tests/CEFLinkSummary'
$fixture = Join-Path $test 'Support'
$bridge = Join-Path $PSScriptRoot 'Frameworks/CraCEF/CraCEF.swift'
$bridgeObject = Join-Path $work 'CraCEF.obj'
$geometry = Join-Path $PSScriptRoot 'Frameworks/CoreGraphics/Geometry.swift'
$geometryObject = Join-Path $work 'CoreGraphics.obj'
$fixtureObjects = foreach ($name in 'LoopbackFixture', 'TestWindow') {
    $object = Join-Path $work "$name.obj"
    & (Get-Command cl.exe).Source /nologo /c /MD /O2 /EHsc /std:c++20 /utf-8 "/Fo$object" (Join-Path $fixture "$name.cpp") | Out-Host
    $object
}
$common = @('-target', 'x86_64-unknown-windows-msvc', '-swift-version', '5', '-I', $work, '-I', $fixture,
    '-module-cache-path', (Join-Path $work 'module-cache'))
& $swift @common -parse-as-library -static -emit-object -emit-module -module-name CraCEF `
    -emit-module-path (Join-Path $work 'CraCEF.swiftmodule') -o $bridgeObject $bridge
& $swift @common -parse-as-library -static -emit-object -emit-module -module-name CoreGraphics `
    -emit-module-path (Join-Path $work 'CoreGraphics.swiftmodule') -o $geometryObject $geometry

$sources = @(Get-Content -LiteralPath (Join-Path $test 'sources.txt') |
    ForEach-Object { (Get-Item -LiteralPath (Join-Path $repo $_)).FullName })
$siteKey = Join-Path $work 'SiteKey.windows.swift'
& $translator --extract-site-key (Join-Path $repo 'Packages/CraCore/Sources/CraCore/LinkRouting.swift') $siteKey
$sources += $siteKey
$sources += Join-Path $test 'main.swift'
$compiled = Join-Path $work 'CraCefLinkSummaryTests.exe'
& $swift @common -parse-as-library -whole-module-optimization -emit-executable -module-name CraCefLinkSummaryTests `
    -o $compiled @sources $bridgeObject $geometryObject @fixtureObjects `
    -Xlinker ws2_32.lib -Xlinker user32.lib -Xlinker gdi32.lib
$harness = Join-Path $app 'CraCefLinkSummaryTests.exe'
Copy-Item -LiteralPath $compiled -Destination $harness -Force
Copy-CraSwiftRuntime $swift $harness $app
Copy-CraSwiftRuntime $swift $client $cef
Write-Host "Built $harness and the sandboxed CEF 156 runtime in $cef."
