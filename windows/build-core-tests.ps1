#requires -Version 7.4
[CmdletBinding()]
param(
    [string] $CoreBuildDirectory,
    [string] $OutputDirectory,
    [string[]] $Suite,
    [switch] $BuildOnly
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-StrictMode -Version Latest

$repo = Split-Path $PSScriptRoot -Parent
if (!$CoreBuildDirectory) { $CoreBuildDirectory = Join-Path $repo 'build/windows-frameworks' }
if (!$OutputDirectory) { $OutputDirectory = Join-Path $repo 'build/windows-core-tests' }
$core = Join-Path (Resolve-Path -LiteralPath $CoreBuildDirectory).Path 'intermediate'
$coreLibrary = Join-Path $core 'CraCore.lib'
if (!(Test-Path -LiteralPath $coreLibrary -PathType Leaf)) {
    throw 'Build the complete CraCore library first with windows/build.ps1 -FullCore.'
}
$output = [IO.Path]::GetFullPath($OutputDirectory)
$work = (New-Item -ItemType Directory -Path (Join-Path $output 'intermediate') -Force).FullName
$app = (New-Item -ItemType Directory -Path (Join-Path $output 'app') -Force).FullName

if (!(Get-Command link.exe -ErrorAction SilentlyContinue) -or !(Get-Command dumpbin.exe -ErrorAction SilentlyContinue)) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    if (!(Test-Path -LiteralPath $vswhere)) { throw 'Install the Visual Studio x64 C++ build tools and Windows SDK.' }
    $installation = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath |
        Select-Object -First 1
    if (!$installation) { throw 'Install the Visual Studio x64 C++ build tools and Windows SDK.' }
    Import-Module (Join-Path $installation 'Common7/Tools/Microsoft.VisualStudio.DevShell.dll')
    Enter-VsDevShell -VsInstallPath $installation -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64' | Out-Null
}

. (Join-Path $PSScriptRoot 'SwiftToolchain.ps1')
$swift = Find-CraSwiftCompiler
$toolchain = Get-Item -LiteralPath $swift
$target = 'x86_64-unknown-windows-msvc'
$info = ((& $swift -print-target-info -target $target) -join [Environment]::NewLine) | ConvertFrom-Json
$version = [regex]::Match($info.compilerVersion, 'Swift version (\d+\.\d+\.\d+)').Groups[1].Value
if (!$version) { throw "Cannot identify the Swift toolchain version from $($info.compilerVersion)." }
$sdk = if ($env:SDKROOT) { Get-Item -LiteralPath $env:SDKROOT }
else { Get-Item -LiteralPath (Join-Path $toolchain.Directory.Parent.Parent.Parent.Parent.FullName "Platforms/$version/Windows.platform/Developer/SDKs/Windows.sdk") }
$testing = Join-Path $sdk.Parent.Parent.FullName "Library/Testing-$version/usr"
$testingModule = Join-Path $testing 'lib/swift/windows'
$testingRuntime = Join-Path $testing 'bin64'
$pluginDirectory = $toolchain.Directory.FullName
$pluginServer = Join-Path $pluginDirectory 'swift-plugin-server.exe'
foreach ($required in (Join-Path $testingModule 'Testing.swiftmodule'), (Join-Path $testingRuntime 'Testing.dll'), $pluginServer) {
    if (!(Test-Path -LiteralPath $required)) { throw "The installed Swift toolchain is missing $required." }
}

$testSource = Join-Path $repo 'Packages/CraCore/Tests/CraCoreTests'
$all = @(Get-ChildItem -LiteralPath $testSource -Recurse -Filter '*.swift' -File | Sort-Object FullName)
$excluded = @{
    AppIconGridTests = 'Requires Apple ImageIO to inspect the macOS application icon.'
    DateComparisonTests = 'Runs the macOS dyld_info executable against Mach-O imports.'
    DevToolsPipeDescriptorsTests = 'Uses macOS POSIX descriptor semantics and macOS system file paths.'
    DirectoryEntryTests = 'Requires the Darwin dirent layout and POSIX virtual-memory APIs.'
    LittleWindowRaiseTests = 'Requires the macOS CoreGraphics window-list dictionary API.'
    LiveFolderPluginArchiveTests = 'Requires the Apple Compression-backed archive implementation.'
    MobilePullHapticsTests = 'Windows Swift 6.4.3 diagnoses the original CGFloat.init overloads as ambiguous.'
    ProtectedVideosTests = 'Asserts the Darwin Foundation HTTPCookie.sameSitePolicy API.'
}
$selected = @($all | Where-Object { !$excluded.ContainsKey($_.BaseName) -and (!$Suite -or $_.BaseName -in $Suite) })
if ($Suite) {
    $names = @($selected | Select-Object -ExpandProperty BaseName)
    $unavailable = @($Suite | Where-Object { $_ -notin $names })
    if ($unavailable.Count) { throw "Unavailable original test files: $($unavailable -join ', ')." }
} else {
    foreach ($name in ($excluded.Keys | Sort-Object)) { Write-Host "Excluded $name.swift. $($excluded[$name])" }
}
if (!$selected.Count) { throw 'No original CraCore test source files were selected.' }
Write-Host "Building $($selected.Count) original CraCore test source files with $($info.compilerVersion)."

$runner = Join-Path $PSScriptRoot 'Tests/CraCoreTesting/Runner.swift'
$rectangleIntersection = Join-Path $PSScriptRoot 'Frameworks/FoundationSupport/RectangleIntersection.swift'
$list = Join-Path $work 'test-sources.rsp'
(@($selected.FullName) + $runner + $rectangleIntersection) | ForEach-Object { '"{0}"' -f $_.Replace('\', '/') } |
    Set-Content -LiteralPath $list -Encoding utf8

$frameworks = Join-Path $PSScriptRoot 'Frameworks'
$flags = @(
    '-target', $target, '-swift-version', '5', '-parse-as-library', '-whole-module-optimization',
    '-module-cache-path', (Join-Path $work 'module-cache'),
    '-I', $core, '-I', $testingModule,
    '-I', (Join-Path $frameworks 'CoreGraphics/WindowsDrawing/include'),
    '-I', (Join-Path $frameworks 'Darwin/SocketSupport'),
    '-I', (Join-Path $frameworks 'FoundationSupport/Compression'),
    '-I', (Join-Path $frameworks 'FoundationSupport/LocaleSupport'),
    '-external-plugin-path', "$pluginDirectory#$pluginServer"
)
$objects = @('CoreGraphics', 'CoreFoundation', 'Darwin', 'CraGraphics', 'Files', 'SocketSupport', 'RawDeflate', 'LocaleSupport',
    'adler32', 'crc32', 'deflate', 'inffast', 'inflate', 'inftrees', 'trees', 'zutil' |
    ForEach-Object { (Get-Item -LiteralPath (Join-Path $core "$_.obj")).FullName })
$system = @('user32', 'gdi32', 'gdiplus', 'ntdll', 'ws2_32', 'icu' | ForEach-Object { '-Xlinker'; "$_.lib" })
$executable = Join-Path $app 'CraCoreTests.exe'
$builtExecutable = Join-Path $work 'CraCoreTests.exe'
$testObject = Join-Path $work 'CraCoreTests.obj'
& $swift @flags -emit-object -module-name CraCoreTests -o $testObject "@$list"
& $swift -target $target -L (Join-Path $testingModule 'x86_64') -emit-executable -o $builtExecutable `
    $testObject $coreLibrary @objects @system

Get-ChildItem -LiteralPath $testingRuntime -File -Filter '*.dll' | Copy-Item -Destination $app -Force
Get-ChildItem -LiteralPath (Join-Path (Split-Path $core -Parent) 'app') -File -Filter '*.dll' |
    Copy-Item -Destination $app -Force
Copy-CraSwiftRuntime $swift $builtExecutable $app
$fixtures = (New-Item -ItemType Directory -Path (Join-Path $app 'CraCore_CraCoreTests.resources/Fixtures') -Force).FullName
Get-ChildItem -LiteralPath (Join-Path $testSource 'Fixtures') -Force | Copy-Item -Destination $fixtures -Recurse -Force
Copy-Item -LiteralPath $builtExecutable -Destination $executable -Force
Write-Host "Built $executable against the complete original CraCore library."

if (!$BuildOnly) {
    $PSNativeCommandUseErrorActionPreference = $false
    & $executable --xunit-output (Join-Path $output 'CraCoreTests.xml')
    exit $LASTEXITCODE
}
