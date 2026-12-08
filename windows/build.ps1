#requires -Version 7.4
[CmdletBinding()]
param(
    [string] $OutputDirectory,
    [switch] $CheckApplication,
    [switch] $BuildApplication,
    [string] $UpstreamSourceRoot,
    [switch] $FullCore,
    [string] $TranslatorExecutable,
    [switch] $IncludeTranslatedControls,
    [string] $TranslatorBuildDirectory,
    [string] $ReleaseBaseURL,
    [string] $ReleasePackageID,
    [string] $ReleasePublicKey,
    [ValidatePattern('^[A-Za-z0-9._-]+$')][string] $ReleaseChannel = 'win-x64',
    [string] $VelopackArchive
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-StrictMode -Version Latest

$repo = Split-Path $PSScriptRoot -Parent
$frameworks = Join-Path $PSScriptRoot 'Frameworks'
$test = Join-Path $PSScriptRoot 'Tests/FrameworkIntegration'
$native = Join-Path $frameworks 'WinHost'
$drawing = Join-Path $frameworks 'SwiftUI/Drawing'
$graphicsDrawing = Join-Path $frameworks 'CoreGraphics/WindowsDrawing'
$controls = Join-Path $frameworks 'AppKit/Drawing'
$sockets = Join-Path $frameworks 'Darwin/SocketSupport'
$fileAssociations = Join-Path $frameworks 'UniformTypeIdentifiers/Native'
$thumbnails = Join-Path $frameworks 'QuickLookThumbnailing/Native'
$compression = Join-Path $frameworks 'FoundationSupport/Compression'
$localeSupport = Join-Path $frameworks 'FoundationSupport/LocaleSupport'
$commonCrypto = Join-Path $frameworks 'CommonCrypto'
$sqlite = Join-Path $frameworks 'SQLite3'
$rawLZ4 = Join-Path $frameworks 'Compression'
$syncIdentity = Join-Path $frameworks 'AppSupport/SyncIdentityNative'
$processMetrics = Join-Path $frameworks 'AppSupport/ProcessMetrics'
$support = Join-Path $test 'Support'
if ($CheckApplication -and $BuildApplication) {
    throw 'Choose either -CheckApplication or -BuildApplication.'
}
$application = $CheckApplication -or $BuildApplication
$originalCore = @()
$originalApp = @()
$originalSettingsMerge = $null
if ($UpstreamSourceRoot) {
    if (!$application) { throw 'Use -UpstreamSourceRoot with -CheckApplication or -BuildApplication.' }
    $FullCore = $true
    $UpstreamSourceRoot = (Resolve-Path -LiteralPath $UpstreamSourceRoot).Path
    $revision = git -C $UpstreamSourceRoot rev-parse HEAD
    if ($LASTEXITCODE -ne 0) { throw 'Pass a Git checkout of the upstream release.' }
    . (Join-Path $PSScriptRoot 'FullCore.ps1')
    $originalCore = @(Get-CraOriginalSwiftSources -Checkout $UpstreamSourceRoot -Revision $revision -Directory 'Packages/CraCore/Sources/CraCore')
    $originalApp = @(Get-CraOriginalSwiftSources -Checkout $UpstreamSourceRoot -Revision $revision -Directory 'Sources/Cra')
    $mergeSource = Join-Path $UpstreamSourceRoot 'Packages/CraCore/Sources/CraCore/SettingsMerge.swift'
    if ($mergeSource -in $originalCore) {
        $mergeBlob = git -C $UpstreamSourceRoot hash-object --no-filters -- $mergeSource
        # The bridge implements the single equality call in this verified implementation.
        if ($mergeBlob -ceq 'ef53eeacde276844f304e29b4054e5823cf1568f') { $originalSettingsMerge = $mergeSource }
    }
} elseif ($application) {
    $sourceVerifier = Join-Path $PSScriptRoot 'verify-upstream-sources.py'
    & python.exe $sourceVerifier
}

function Confirm-CraApplicationSources {
    if ($UpstreamSourceRoot) {
        $null = Get-CraOriginalSwiftSources -Checkout $UpstreamSourceRoot -Revision $revision -Directory 'Packages/CraCore/Sources/CraCore'
        $null = Get-CraOriginalSwiftSources -Checkout $UpstreamSourceRoot -Revision $revision -Directory 'Sources/Cra'
    } else {
        & python.exe $sourceVerifier
    }
}
$linksPaneProofEnabled = $FullCore -and $IncludeTranslatedControls
if ($application -and $IncludeTranslatedControls) {
    throw 'The original application and translated-control harness are separate builds.'
}
if ($BuildApplication) {
    if (!$ReleaseBaseURL -or !$ReleasePackageID -or !$ReleasePublicKey) {
        throw '-BuildApplication requires -ReleaseBaseURL, -ReleasePackageID, and -ReleasePublicKey for signed updates.'
    }
    $FullCore = $true
}
if (!$OutputDirectory) {
    $buildDirectory = if ($BuildApplication) { 'build/windows-application' } else { 'build/windows-frameworks' }
    $OutputDirectory = Join-Path $repo $buildDirectory
}
$output = [IO.Path]::GetFullPath($OutputDirectory)
$work = Join-Path $output 'intermediate'
$null = New-Item -ItemType Directory -Path $work -Force

if ($application) {
    $audit = Join-Path $work 'application-audit'
    $null = New-Item -ItemType Directory -Path $audit -Force
    if ($FullCore) {
        . (Join-Path $PSScriptRoot 'UpdateConfiguration.ps1')
        $updateConfig = Join-Path $audit 'WindowsUpdateBuildConfiguration.swift'
        if ($BuildApplication) {
            Write-CraUpdateConfiguration -Path $updateConfig -ReleaseBaseURL $ReleaseBaseURL `
                -ReleasePackageID $ReleasePackageID -ReleasePublicKey $ReleasePublicKey -ReleaseChannel $ReleaseChannel
        } else {
            Write-CraUpdateConfiguration -Path $updateConfig
        }
    }
}

if (!(Get-Command cl.exe -ErrorAction SilentlyContinue) -or !(Get-Command dumpbin.exe -ErrorAction SilentlyContinue)) {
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

$target = 'x86_64-unknown-windows-msvc'
$common = @('-target', $target, '-swift-version', '5', '-module-cache-path', (Join-Path $work 'module-cache'),
    '-I', $work, '-I', $native, '-I', $sockets, '-I', $compression, '-I', $localeSupport, '-I', $fileAssociations, '-I', $thumbnails, '-I', $commonCrypto, '-I', $sqlite, '-I', $rawLZ4, '-I', $syncIdentity, '-I', $processMetrics,
    '-I', (Join-Path $drawing 'include'), '-I', (Join-Path $graphicsDrawing 'include'), '-I', (Join-Path $controls 'include'))
$cl = (Get-Command cl.exe).Source
& $swift --version

function Get-SwiftSources([string] $Directory) {
    @(Get-ChildItem -LiteralPath $Directory -Filter '*.swift' -File -Recurse | Sort-Object FullName | ForEach-Object FullName)
}

function Build-Framework([string] $Name, [string[]] $GeneratedSources = @()) {
    $sources = @(Get-SwiftSources (Join-Path $frameworks $Name)) + $GeneratedSources
    if (!$sources) { throw "No sources for $Name." }
    Write-Host "Compiling $Name compatibility module."
    $drawingOptions = @(if ($Name -in 'AppKit', 'CoreGraphics') { '-O' })
    & $swift @common @drawingOptions -parse-as-library -static -whole-module-optimization -emit-object -emit-module -module-name $Name `
        -emit-module-path (Join-Path $work "$Name.swiftmodule") -o (Join-Path $work "$Name.obj") @sources
}

Build-Framework 'UniformTypeIdentifiers'
Build-Framework 'CoreFoundation'
Build-Framework 'CoreGraphics'
Build-Framework 'Darwin'
Build-Framework 'AppKit'
Build-Framework 'CoreImage'
Build-Framework 'QuartzCore'
Build-Framework 'QuickLookThumbnailing'
Build-Framework 'ImageIO'
Build-Framework 'SwiftUI'
$foundationSupport = @(Get-SwiftSources (Join-Path $frameworks 'FoundationSupport'))
$coreSupport = $foundationSupport + @(Get-SwiftSources (Join-Path $frameworks 'CraCoreSupport'))

$coreLibrary = $null
if ($FullCore) {
    . (Join-Path $PSScriptRoot 'DisplayProjection.ps1')
    $displayProjection = Build-CraDisplayProjection -Compiler $swift -CompilerFlags $common -IntermediateDirectory $work
    $common += '-I', $displayProjection.Include, '-I', (Join-Path $frameworks 'IOKitPowerSources/Native')
    Build-Framework 'IOKitPowerSources'
    Build-Framework 'IOKit'
    Build-Framework 'AVFoundation'
    . (Join-Path $PSScriptRoot 'FullCore.ps1')
    if (!$UpstreamSourceRoot -and !$TranslatorExecutable) {
        if (!$TranslatorBuildDirectory) { $TranslatorBuildDirectory = Join-Path $work 'translator-build' }
        $TranslatorExecutable = Build-CraTranslator $swift (Join-Path $PSScriptRoot 'Translator') $TranslatorBuildDirectory
    }
    $coreLibrary = Build-CraCompleteCore -Compiler $swift -CompilerFlags $common -PackageDirectory (Join-Path $repo 'Packages/CraCore') -PlatformSources $coreSupport -IntermediateDirectory $work -Translator $TranslatorExecutable -OriginalInputs $originalCore -OriginalSettingsMerge $originalSettingsMerge
    Build-Framework 'os'
}

if ($linksPaneProofEnabled) {
    $common += '-I', (Join-Path $frameworks 'CraCEF/Transport/include'), '-I', (Join-Path $frameworks 'CraCEF/HostedStartup')
    Build-Framework 'CraCEF'
}

if ($application) {
    # Prepare one canonical source list for both typechecking and linking Cra.
    $app = if ($UpstreamSourceRoot) { $originalApp } else { Get-SwiftSources (Join-Path $repo 'Sources/Cra') }
    if ($FullCore) {
        $security = Join-Path $frameworks 'Security/Native'
        $common += @('-I', (Join-Path $frameworks 'Sparkle/UpdateHost/include'),
            '-I', (Join-Path $frameworks 'CraCEF/Transport/include'), '-I', (Join-Path $frameworks 'CraCEF/HostedStartup'),
            '-I', (Join-Path $frameworks 'Carbon/Native'),
            '-I', $security)
        . (Join-Path $PSScriptRoot 'CryptoCompatibility.ps1')
        $crypto = Build-CraCryptoCompatibility -Compiler $swift -ScratchDirectory (Join-Path $work 'crypto')
        $common += '-I', $crypto.ModuleDirectory, '-module-alias', 'CryptoKit=Crypto'
        . (Join-Path $PSScriptRoot 'SecurityCompatibility.ps1')
        $securityObjects = Build-CraSecurityCompatibility -Compiler $swift -CompilerFlags $common -IntermediateDirectory $work
        Build-Framework 'Carbon'
        Build-Framework 'CraCEF'
        Build-Framework 'Sparkle' @($updateConfig)
        if ($UpstreamSourceRoot) {
            Build-Framework 'AudioToolbox'
            Build-Framework 'ServiceManagement' @((Join-Path $frameworks 'AppSupport/WindowsLaunchAtLogin.swift'))
        }
    }
    $appList = Join-Path $audit 'app-sources.rsp'
    $appInputs = @($app)
    if ($FullCore -and !$UpstreamSourceRoot) {
        $appInputs = @(foreach ($file in $app) {
            $adaptation = if ($file -eq (Join-Path $repo 'Sources/Cra/App/NewestCopy.swift')) {
                '--adapt-newest-copy-signing'
            } elseif ($file -eq (Join-Path $repo 'Sources/Cra/App/main.swift') -or (Select-String -LiteralPath $file -Pattern '#\s*selector\b|@objc(?:Members)?\b|\b(?:browser|windowDidBecomeKey|windowDidResignKey|windowDidResize|menuNeedsUpdate)\s*\?|\bextension\s+(?:AppKit\.)?NSColor\b|@convention\s*\(\s*c\s*\)|as\s+AnyObject\s*\)\s*\.responds\s*\(' -Quiet)) {
                '--prepare-application'
            }
            if ($adaptation) {
                $relative = [IO.Path]::GetRelativePath($repo, $file)
                $translated = Join-Path $audit "generated/$relative"
                $null = New-Item -ItemType Directory -Force -Path (Split-Path $translated)
                if ($adaptation -eq '--prepare-application') {
                    & $TranslatorExecutable $adaptation $file $translated
                } else {
                    & $TranslatorExecutable $adaptation $file $translated | Out-Host
                    $translated
                }
            } else { $file }
        })
    }
    if ($FullCore) {
        $appInputs += Get-SwiftSources (Join-Path $frameworks 'AppSupport')
    }
    $appInputs += Join-Path $frameworks 'FoundationSupport/RectangleIntersection.swift'
    $appResponse = ($appInputs | ForEach-Object { '"{0}"' -f ($_.Replace('\', '/')) }) -join [Environment]::NewLine
    $appResponse += [Environment]::NewLine
    if (!(Test-Path -LiteralPath $appList) -or [IO.File]::ReadAllText($appList) -cne $appResponse) {
        [IO.File]::WriteAllText($appList, $appResponse)
    }
}

if ($application) {
    # Gate product linking on the same original-source diagnostics as the audit.
    if ($originalSettingsMerge) {
        $common += '-I', (Join-Path $frameworks 'SettingsMergeSupport/ObjC'),
            '-Xfrontend', '-import-module', '-Xfrontend', 'CraCoreSettingsMerge'
    }
    $PSNativeCommandUseErrorActionPreference = $false
    $coreStatus = 0
    if (!$FullCore) {
        $core = Get-SwiftSources (Join-Path $repo 'Packages/CraCore/Sources/CraCore')
        $coreList = Join-Path $audit 'core-sources.rsp'
        ($core + $coreSupport) | ForEach-Object { '"{0}"' -f ($_.Replace('\', '/')) } |
            Set-Content -LiteralPath $coreList -Encoding utf8
        Write-Host "Checking the original CraCore module ($($core.Count) Swift files)."
        & $swift @common -parse-as-library -emit-module -module-name CraCore `
            -emit-module-path (Join-Path $audit 'CraCore.swiftmodule') "@$coreList"
        $coreStatus = $LASTEXITCODE
    }
    Write-Host "Checking the original Cra application ($($app.Count) Swift files)."
    # Swift's primary-file driver stops after the first failed source. The
    # compatibility audit checks all sources together so later gaps are visible.
    $typecheckOptions = @()
    if ($CheckApplication) { $typecheckOptions += '-whole-module-optimization' }
    & $swift @common -I $audit @typecheckOptions -typecheck -module-name Cra "@$appList"
    $appStatus = $LASTEXITCODE
    if ($coreStatus -ne 0 -or $appStatus -ne 0) {
        throw "Original application check failed (CraCore $coreStatus, Cra $appStatus)."
    }
    if ($CheckApplication) {
        $PSNativeCommandUseErrorActionPreference = $true
        Confirm-CraApplicationSources
        return
    }
    $PSNativeCommandUseErrorActionPreference = $true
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

. (Join-Path $PSScriptRoot 'LZ4.ps1')
$lz4 = Get-CraLZ4Source -IntermediateDirectory $work

$nativeSources = @(
    @{ Directory = $native; File = 'WinHost.c'; Standard = '/std:c17' }
    @{ Directory = $native; File = 'WinSaveDialog.c'; Standard = '/std:c17' }
    @{ Directory = $native; File = 'WinDefaultBrowser.c'; Standard = '/std:c17' }
    @{ Directory = $native; File = 'WinWorkspace.cpp'; Standard = '/std:c++17' }
    @{ Directory = $native; File = 'WinStatusItem.c'; Standard = '/std:c17' }
    @{ Directory = $native; File = 'WinDisplayLink.c'; Standard = '/std:c17' }
    @{ Directory = $native; File = 'WinAppearance.cpp'; Standard = '/std:c++17' }
    @{ Directory = $native; File = 'WinHaptics.cpp'; Standard = '/std:c++17' }
    @{ Directory = $native; File = 'WinPaint.cpp'; Standard = '/std:c++17' }
    @{ Directory = $native; File = 'WinAccessibility.cpp'; Standard = '/std:c++17' }
    @{ Directory = $native; File = 'WinDragDrop.cpp'; Standard = '/std:c++17' }
    @{ Directory = $native; File = 'WinMedia.cpp'; Standard = '/std:c++17' }
    @{ Directory = $native; File = 'WinNotifications.cpp'; Standard = '/std:c++17' }
    @{ Directory = $drawing; File = 'CraDrawing.cpp'; Standard = '/std:c++17' }
    @{ Directory = $thumbnails; File = 'ThumbnailSupport.cpp'; Standard = '/std:c++17' }
    @{ Directory = $graphicsDrawing; File = 'CraGraphics.cpp'; Standard = '/std:c++17' }
    @{ Directory = $controls; File = 'ControlDrawing.cpp'; Standard = '/std:c++17' }
    @{ Directory = $processMetrics; File = 'ProcessMetrics.cpp'; Standard = '/std:c++17' }
    @{ Directory = $sockets; File = 'SocketSupport.c'; Standard = '/std:c17' }
    @{ Directory = $sockets; File = 'Files.c'; Standard = '/std:c17' }
    @{ Directory = $fileAssociations; File = 'FileAssociations.c'; Standard = '/std:c17' }
    @{ Directory = $compression; File = 'RawDeflate.c'; Standard = '/std:c17' }
    @{ Directory = $rawLZ4; File = 'Compression.c'; Standard = '/std:c17' }
    @{ Directory = $lz4; File = 'lz4.c'; Standard = '/std:c17' }
    @{ Directory = $localeSupport; File = 'LocaleSupport.cpp'; Standard = '/std:c++17' }
    @{ Directory = $commonCrypto; File = 'CommonCrypto.c'; Standard = '/std:c17' }
    @{ Directory = $syncIdentity; File = 'SyncIdentity.cpp'; Standard = '/std:c++17' }
)
if ($FullCore) {
    $nativeSources += @{ Directory = (Join-Path $frameworks 'IOKitPowerSources/Native'); File = 'PowerSource.c'; Standard = '/std:c17' }
}
if ($BuildApplication -or $linksPaneProofEnabled) {
    $nativeSources += @{ Directory = (Join-Path $frameworks 'CraCEF/Transport'); File = 'CraCefTransport.cpp'; Standard = '/std:c++17' }
}
if ($BuildApplication) {
    $nativeSources += @{ Directory = (Join-Path $frameworks 'Carbon/Native'); File = 'CarbonKeyboard.c'; Standard = '/std:c17' }
} else {
    $nativeSources += @{ Directory = $support; File = 'TestSupport.c'; Standard = '/std:c17' }
}
$nativeSources += @('adler32.c', 'crc32.c', 'deflate.c', 'inffast.c', 'inflate.c', 'inftrees.c', 'trees.c', 'zutil.c' |
    ForEach-Object { @{ Directory = $zlib; File = $_; Standard = '/std:c17' } })
$objects = $nativeSources | ForEach-Object {
    $source = Join-Path $_.Directory $_.File
    $object = Join-Path $work ([IO.Path]::GetFileNameWithoutExtension($_.File) + '.obj')
    $flags = @('/nologo', '/c', '/MD', '/O2', '/utf-8', $_.Standard)
    if ($_.Standard -eq '/std:c++17') { $flags += '/EHsc' }
    & $cl @flags "/I$native" "/I$drawing/include" "/I$zlib" "/I$lz4" "/Fo$object" $source | Out-Host
    $object
}

$frameworkObjects = @('CoreGraphics', 'CoreFoundation', 'Darwin', 'AppKit', 'QuartzCore', 'SwiftUI', 'UniformTypeIdentifiers', 'QuickLookThumbnailing', 'ImageIO' | ForEach-Object { Join-Path $work "$_.obj" })
$system = @('user32', 'gdi32', 'gdiplus', 'windowscodecs', 'msimg32', 'ole32', 'uuid', 'ntdll', 'ws2_32', 'icu', 'shell32', 'bcrypt', 'runtimeobject', 'advapi32', 'comctl32' |
    ForEach-Object { '-Xlinker'; "$_.lib" })

if ($BuildApplication) {
    . (Join-Path $PSScriptRoot 'NativeUpdateHost.ps1')
    $updateHost = Build-CraNativeUpdateHost $work $cl $VelopackArchive
    $appFrameworkObjects = @('AVFoundation', 'os', 'Carbon', 'IOKitPowerSources', 'IOKit', 'CraCEF', 'Sparkle' |
        ForEach-Object { Join-Path $work "$_.obj" })
    if ($UpstreamSourceRoot) {
        $appFrameworkObjects += @('AudioToolbox', 'ServiceManagement' | ForEach-Object { Join-Path $work "$_.obj" })
        $system += '-Xlinker', 'winmm.lib'
    }
    $appNativeObjects = @($displayProjection.Objects) + @($updateHost.Objects)
    $builtDLL = Join-Path $audit 'CraApp.dll'
    Write-Host "Building the original Cra application ($($app.Count) Swift files)."
    & $swift @common -parse-as-library -whole-module-optimization -emit-library -module-name Cra -o $builtDLL `
        "@$appList" $coreLibrary $crypto.Library @frameworkObjects @appFrameworkObjects @objects `
        @securityObjects @appNativeObjects @system `
        -Xlinker $updateHost.Library -Xlinker winhttp.lib -Xlinker powrprof.lib `
        -Xlinker /EXPORT:CraStartWindowsBrowser
    $exports = & dumpbin.exe /nologo /exports $builtDLL
    if (!($exports -match '^\s+\d+\s+[0-9A-F]+\s+[0-9A-F]+\s+CraStartWindowsBrowser\s*$')) {
        throw "CraApp.dll is missing the CraStartWindowsBrowser export."
    }
    Confirm-CraApplicationSources
    $appOutput = Join-Path $output 'app'
    $null = New-Item -ItemType Directory -Path $appOutput -Force
    $dll = Join-Path $appOutput 'CraApp.dll'
    [IO.File]::Move($builtDLL, $dll, $true)
    Write-Host "Built $dll from the original Cra application."
    return
}

$sourcePaths = @(
    if ($FullCore) {
        'Sources/Cra/App/CraCoreExports.swift'
        'Sources/Cra/Perf/Perf.swift'
        'Sources/Cra/Services/CraLog.swift'
        'Sources/Cra/Services/Persistence.swift'
        'Sources/Cra/Services/AskOnPageDocument.swift'
        'Sources/Cra/Services/AppIconManager.swift'
        'Sources/Cra/Services/CaptureAccess.swift'
        'Sources/Cra/Services/Scheduler.swift'
    }
    else { Get-Content -LiteralPath (Join-Path $test 'core-sources.txt') }
    'Sources/Cra/UI/DevToolsResizeHandle.swift'
    'Sources/Cra/UI/TooltipCover.swift'
    'Sources/Cra/UI/BrandMark.swift'
    'Sources/Cra/UI/SplitView/SplitDraggerHandleView.swift'
    'Sources/Cra/UI/Windows/SidebarWheel.swift'
)
$sources = @($sourcePaths | ForEach-Object { (Get-Item -LiteralPath (Join-Path $repo $_)).FullName })
$coreArguments = @()
if ($FullCore) { $coreArguments = @('-D', 'CRA_COMPLETE_CORE', $coreLibrary)
    $sources += Get-SwiftSources (Join-Path $frameworks 'AppSupport')
    $sources += Join-Path $test 'PersistenceChecks.swift'
    $sources += Join-Path $test 'DocumentTypeChecks.swift'
    $sources += Join-Path $test 'CaptureAccessChecks.swift'
    $sources += (Join-Path $test 'TrackingEventChecks.swift'), (Join-Path $test 'BezierDrawingChecks.swift')
    $sources += (Join-Path $test 'IconPixelChecks.swift'), (Join-Path $test 'WindowIconChecks.swift'), (Join-Path $test 'HostedQuitChecks.swift')
    $sources += (Join-Path $repo 'Sources/Cra/Perf/MainLoopObserver.swift'), (Join-Path $test 'MainLoopChecks.swift')
    $sources += (Join-Path $repo 'Sources/Cra/UI/ReduceTransparency.swift'), (Join-Path $test 'DisplayAccessibilityChecks.swift')
    $coreArguments += (Join-Path $work 'os.obj'), (Join-Path $work 'AVFoundation.obj'), (Join-Path $work 'IOKitPowerSources.obj'),
        '-Xlinker', 'runtimeobject.lib', '-Xlinker', 'powrprof.lib'
    $coreArguments += $displayProjection.Objects
}
else {
    $sources += $foundationSupport
    $sources += Join-Path $frameworks 'AppSupport/WeakCollections.swift'
}
$sources += Join-Path $test 'WeakCollectionChecks.swift'
$sources += (Join-Path $test 'GeometryChecks.swift'), (Join-Path $test 'AppearanceChecks.swift')
$sources += (Join-Path $test 'ColorBridgeChecks.swift'), (Join-Path $test 'ObservationChecks.swift')
$sources += Join-Path $test 'CompressionChecks.swift'
$sources += Join-Path $test 'LibraryDrawingChecks.swift'
$sources += Join-Path $test 'main.swift'
$appOutput = Join-Path $output 'app'
$null = New-Item -ItemType Directory -Path $appOutput -Force
$executable = Join-Path $appOutput 'CraFrameworkTests.exe'
$builtExecutable = Join-Path $work 'CraFrameworkTests.exe'
& $swift @common -I $support -whole-module-optimization -emit-executable -module-name CraFrameworkTests -o $builtExecutable `
    @sources @coreArguments @objects @frameworkObjects @system
Copy-Item -LiteralPath $builtExecutable -Destination $executable -Force

$imageRoundTripSources = @(
    (Join-Path $repo 'Sources/Cra/UI/Windows/CaptureImageComposition.swift')
    (Join-Path $repo 'Sources/Cra/Services/Import/ExtensionImporter.swift')
    (Join-Path $repo 'Packages/CraCore/Sources/CraCore/ExtensionIcons.swift')
    (Join-Path $PSScriptRoot 'Tests/ImageRoundTrip/Checks.swift')
    (Join-Path $PSScriptRoot 'Tests/ImageRoundTrip/main.swift')
)
$imageRoundTripProof = Join-Path $appOutput 'CraImageRoundTripTests.exe'
& $swift @common -whole-module-optimization -emit-executable -module-name CraImageRoundTripTests `
    -o $imageRoundTripProof @imageRoundTripSources @coreArguments @objects @frameworkObjects @system
Copy-CraSwiftRuntime $swift $imageRoundTripProof $appOutput
Write-Host "Built $imageRoundTripProof using the original Capture Editor image composition."

$brand = Join-Path $appOutput 'brand'
$null = New-Item -ItemType Directory -Path $brand -Force
foreach ($name in 'cra-mark@2x.png', 'cra-mark-mono.png') {
    Copy-Item -LiteralPath (Join-Path $repo "resources/brand/$name") -Destination $brand -Force
}
if ($FullCore) {
    $watchSources = @('Sources/Cra/App/CraCoreExports.swift', 'Sources/Cra/Perf/Perf.swift',
        'Sources/Cra/Services/Persistence.swift', 'Sources/Cra/Services/CraLog.swift', 'Sources/Cra/Services/Scheduler.swift',
        'Sources/Cra/Services/PageWatchService.swift', 'Sources/Cra/Services/PageWatchNotifier.swift',
        'Tests/Support/ManualScheduler.swift', 'Tests/PageWatchServiceTests.swift' | ForEach-Object { Join-Path $repo $_ })
    $watchTest = Join-Path $appOutput 'CraPageWatchServiceTests.exe'
    & $swift @common -parse-as-library -whole-module-optimization -emit-executable -module-name CraPageWatchServiceTests `
        -o $watchTest @watchSources @coreArguments @frameworkObjects @objects @system
    Copy-CraSwiftRuntime $swift $watchTest $appOutput
    $icons = Join-Path $appOutput 'app-icons'
    $null = New-Item -ItemType Directory -Path $icons -Force
    Copy-Item -Path (Join-Path $repo 'resources/app-icons/*.png') -Destination $icons -Force
    $fonts = Join-Path $appOutput 'fonts'
    $licenses = Join-Path $appOutput 'licenses'
    $null = New-Item -ItemType Directory -Path $fonts, $licenses -Force
    Copy-Item -LiteralPath (Join-Path $repo 'resources/fonts/Ionicons.ttf') -Destination $fonts -Force
    Copy-Item -LiteralPath (Join-Path $repo 'resources/licenses/Ionicons.txt') -Destination $licenses -Force
}
Copy-Item -LiteralPath (Join-Path $zlib 'LICENSE') -Destination (Join-Path $appOutput 'ZLIB-LICENSE.txt') -Force
Copy-Item -LiteralPath (Join-Path $lz4 'LICENSE') -Destination (Join-Path $appOutput 'LZ4-LICENSE.txt') -Force
Copy-CraSwiftRuntime $swift $executable $appOutput
Write-Host "Built $executable from $($sourcePaths.Count) original Cra Swift files."

if ($IncludeTranslatedControls) {
    $statusProbe = Join-Path $PSScriptRoot 'Tests/StatusBarItem/Native'
    $statusProbeObject = Join-Path $work 'StatusBarProbe.obj'
    & $cl /nologo /c /MD /EHsc /std:c++17 /utf-8 "/Fo$statusProbeObject" (Join-Path $statusProbe 'StatusBarProbe.cpp')
    $statusProof = Join-Path $appOutput 'CraStatusBarTests.exe'
    & $swift @common -I $statusProbe -whole-module-optimization -emit-executable -module-name CraStatusBarTests `
        -o $statusProof (Join-Path $PSScriptRoot 'Tests/StatusBarItem/main.swift') `
        (Join-Path $repo 'Sources/Cra/App/MenuBarItem.swift') $statusProbeObject @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $statusProof $appOutput
    Write-Host "Built $statusProof from the original MenuBarItem and the Windows notification area."

    if ($FullCore) {
        $perfProof = Join-Path $appOutput 'CraProcessSamplerTests.exe'
        $perfSources = @('Sources/Cra/App/CraCoreExports.swift','windows/Frameworks/AppSupport/WindowsProcessSampler.swift',
                         'windows/Tests/ProcessSampler/main.swift' | ForEach-Object { Join-Path $repo $_ })
        & $swift @common -whole-module-optimization -emit-executable -module-name CraProcessSamplerTests `
            -o $perfProof @perfSources $coreLibrary @objects @frameworkObjects @system
        Copy-CraSwiftRuntime $swift $perfProof $appOutput
    }
    if (!$TranslatorBuildDirectory) { $TranslatorBuildDirectory = Join-Path $work 'translator' }
    $translator = if ($TranslatorExecutable) { $TranslatorExecutable }
        else { Build-CraTranslator $swift (Join-Path $PSScriptRoot 'Translator') $TranslatorBuildDirectory }
    $original = Join-Path $repo 'Sources/Cra/UI/SplitView/InfoBarStrip.swift'
    $generated = Join-Path $work 'InfoBarStrip.windows.swift'
    & $translator $original $generated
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
    Copy-CraSwiftRuntime $swift $infoBarTest $appOutput
    Write-Host "Built $infoBarTest with the generated typed button actions."

    $historySources = @(foreach ($relative in @('Sources/Cra/UI/BackForwardMenuView.swift',
                                                  'Sources/Cra/UI/Sidebar/SidebarCreationMenu.swift')) {
        $source = Join-Path $repo $relative
        $adapted = Join-Path $work ([IO.Path]::GetFileNameWithoutExtension($source) + '.windows.swift')
        & $translator --prepare-application $source $adapted
    })
    $historySources += @(
        (Join-Path $repo 'Packages/CraCore/Sources/CraCore/BackForwardMenu.swift')
        (Join-Path $repo 'Sources/Cra/UI/Sidebar/ArcMenuMotion.swift')
        (Join-Path $PSScriptRoot 'Tests/OriginalHistoryMenu/main.swift')
    )
    $historyProof = Join-Path $appOutput 'CraOriginalHistoryMenuTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraOriginalHistoryMenuTests `
        -o $historyProof @historySources @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $historyProof $appOutput
    Write-Host "Built $historyProof from the original history and sidebar menus."

    $mainWindowPresentation = Join-Path $repo 'Sources/Cra/UI/Windows/MainWindowPresentation.swift'
    $presentationTest = Join-Path $PSScriptRoot 'Tests/WindowPresentation/main.swift'
    $presentationProof = Join-Path $appOutput 'CraWindowPresentationTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraWindowPresentationTests `
        -o $presentationProof $mainWindowPresentation $presentationTest @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $presentationProof $appOutput
    $occlusionProof = Join-Path $appOutput 'CraWindowOcclusionTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraWindowOcclusionTests `
        -o $occlusionProof $mainWindowPresentation (Join-Path $PSScriptRoot 'Tests/WindowOcclusion/main.swift') @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $occlusionProof $appOutput
    $geometryReaderProof = Join-Path $appOutput 'CraSwiftUIGeometryTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraSwiftUIGeometryTests `
        -o $geometryReaderProof (Join-Path $PSScriptRoot 'Tests/SwiftUIGeometry/main.swift') @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $geometryReaderProof $appOutput
    Write-Host "Built $presentationProof from the original main window setup."

    $windowFocusTest = Join-Path $PSScriptRoot 'Tests/WindowFocusAndBackground/main.swift'
    $windowFocusProof = Join-Path $appOutput 'CraWindowFocusAndBackgroundTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraWindowFocusAndBackgroundTests `
        -o $windowFocusProof $mainWindowPresentation $windowFocusTest @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $windowFocusProof $appOutput
    Write-Host "Built $windowFocusProof from the original main window content setup."

    $shadowTest = Join-Path $PSScriptRoot 'Tests/WindowShadowAndHaptics/main.swift'
    $shadowProof = Join-Path $appOutput 'CraWindowShadowAndHapticsTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraWindowShadowAndHapticsTests `
        -o $shadowProof $shadowTest @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $shadowProof $appOutput
    $appKitShadowTest = Join-Path $PSScriptRoot 'Tests/AppKitShadows/main.swift'
    $appKitShadowProof = Join-Path $appOutput 'CraAppKitShadowTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraAppKitShadowTests `
        -o $appKitShadowProof $appKitShadowTest @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $appKitShadowProof $appOutput
    Write-Host "Built $shadowProof for native window shadows and input haptics."

    $geometryTest = Join-Path $PSScriptRoot 'Tests/WindowGeometry/main.swift'
    $pageHostStrip = Join-Path $repo 'Packages/CraCore/Sources/CraCore/ScreenshotPick.swift'
    $geometryProof = Join-Path $appOutput 'CraWindowGeometryTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraWindowGeometryTests `
        -o $geometryProof $geometryTest $pageHostStrip @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $geometryProof $appOutput
    Write-Host "Built $geometryProof with native window geometry and original PageHostStrip rules."

    $notificationFolder = Join-Path $work 'NotificationSelectors'
    $null = New-Item -ItemType Directory -Path $notificationFolder -Force
    $notificationTest = Join-Path $notificationFolder 'main.swift'
    $nowPlayingObserver = Join-Path $notificationFolder 'NowPlayingFillNotifications.windows.swift'
    & $translator --prepare-application (Join-Path $PSScriptRoot 'Tests/NotificationSelectors/main.swift') $notificationTest
    & $translator --prepare-application (Join-Path $repo 'Sources/Cra/UI/Sidebar/NowPlayingFillNotifications.swift') $nowPlayingObserver
    $notificationProof = Join-Path $appOutput 'CraNotificationSelectorsTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraNotificationSelectorsTests `
        -o $notificationProof $notificationTest $nowPlayingObserver @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $notificationProof $appOutput
    Write-Host "Built $notificationProof with the original Now Playing fill observers."

    $menuCheck = Join-Path $PSScriptRoot 'Tests/MenuInteraction'
    $menuSupport = Join-Path $menuCheck 'Native'
    $menuSupportObject = Join-Path $work 'MenuInteractionSupport.obj'
    & $cl /nologo /c /MD /O2 /utf-8 /std:c17 "/Fo$menuSupportObject" (Join-Path $menuSupport 'MenuInteractionSupport.c')
    $menuImageSources = @(
        (Join-Path $repo 'Sources/Cra/UI/ExtensionMenuIcon.swift')
        (Join-Path $PSScriptRoot 'Tests/MenuImages/main.swift')
    )
    $menuImageProof = Join-Path $appOutput 'CraMenuImagesTests.exe'
    & $swift @common -I $support -I $menuSupport -whole-module-optimization -emit-executable -module-name CraMenuImagesTests `
        -o $menuImageProof @menuImageSources @objects @frameworkObjects $menuSupportObject @system
    Copy-CraSwiftRuntime $swift $menuImageProof $appOutput
    Write-Host "Built $menuImageProof with the original Pin Extensions row."
    $environmentSources = @(
        (Join-Path $repo 'Sources/Cra/UI/Settings/AirTrafficControlRouteField.swift')
        (Join-Path $PSScriptRoot 'Tests/SwiftUIEnvironment/main.swift')
    )
    $environmentProof = Join-Path $appOutput 'CraSwiftUIEnvironmentTests.exe'
    & $swift @common -I $menuSupport -whole-module-optimization -emit-executable -module-name CraSwiftUIEnvironmentTests `
        -o $environmentProof @environmentSources @objects @frameworkObjects $menuSupportObject @system
    Copy-CraSwiftRuntime $swift $environmentProof $appOutput
    Write-Host "Built $environmentProof with the original Air Traffic Control route field."

    if ($FullCore) {
        $dragSource = Join-Path $PSScriptRoot 'Tests/DragDestination/DragSource.cpp'
        $dragSourceObject = Join-Path $work 'DragDestinationSource.obj'
        $dragSourceTest = Join-Path $appOutput 'CraDropSourceTests.exe'
        & $cl /nologo /MD /EHsc /std:c++17 /utf-8 "/Fo$dragSourceObject" "/Fe$dragSourceTest" `
            $dragSource /link /SUBSYSTEM:WINDOWS /ENTRY:wmainCRTStartup
        $dragDestinationSources = @(
            (Join-Path $PSScriptRoot 'Tests/DragDestination/main.swift')
            (Join-Path $repo 'Sources/Cra/UI/Sidebar/SidebarDropPasteboard.swift')
        )
        $dragDestinationProof = Join-Path $appOutput 'CraDragDestinationTests.exe'
        & $swift @common -whole-module-optimization -emit-executable -module-name CraDragDestinationTests `
            -o $dragDestinationProof @dragDestinationSources @coreArguments @objects @frameworkObjects @system
        Copy-CraSwiftRuntime $swift $dragDestinationProof $appOutput
        Write-Host "Built $dragDestinationProof with the original sidebar drop parser and a native OLE source."

        $dragSessionSources = @(
            (Join-Path $PSScriptRoot 'Tests/DragSource/main.swift')
            (Join-Path $repo 'Sources/Cra/UI/Sidebar/SidebarEdgePager.swift')
            (Join-Path $repo 'Sources/Cra/UI/Sidebar/SidebarDropPasteboard.swift')
        )
        $dragSessionProof = Join-Path $appOutput 'CraDragSourceTests.exe'
        & $swift @common -whole-module-optimization -emit-executable -module-name CraDragSourceTests `
            -o $dragSessionProof @dragSessionSources @coreArguments @objects @frameworkObjects @system
        Copy-CraSwiftRuntime $swift $dragSessionProof $appOutput
        Write-Host "Built $dragSessionProof with the original sidebar drag payload and reorder policies."

        $fullscreenWindowProof = Join-Path $appOutput 'CraWindowFullscreenTests.exe'
        & $swift @common -whole-module-optimization -emit-executable -module-name CraWindowFullscreenTests `
            -o $fullscreenWindowProof (Join-Path $PSScriptRoot 'Tests/WindowFullscreen/main.swift') `
            (Join-Path $repo 'Sources/Cra/UI/TabSwitcher/TabSwitcherPanel.swift') `
            @coreArguments @objects @frameworkObjects @system
        Copy-CraSwiftRuntime $swift $fullscreenWindowProof $appOutput
        Write-Host "Built $fullscreenWindowProof with native placement and Cra's original fullscreen layout."

        $sidebarSymbolSources = @('FolderIconPickImages', 'FolderSymbolImages' |
            ForEach-Object { Join-Path $repo "Sources/Cra/UI/Sidebar/$_.swift" })
        $sidebarSymbolSources += Join-Path $PSScriptRoot 'Tests/SidebarSymbols/main.swift'
        $sidebarSymbolProof = Join-Path $appOutput 'CraSidebarSymbolTests.exe'
        & $swift @common -whole-module-optimization -emit-executable -module-name CraSidebarSymbolTests `
            -o $sidebarSymbolProof @sidebarSymbolSources @coreArguments @objects @frameworkObjects @system
        Copy-CraSwiftRuntime $swift $sidebarSymbolProof $appOutput
        Write-Host "Built $sidebarSymbolProof with the original folder icon and Favorites artwork."

        $airTrafficSources = @('App/CraCoreExports', 'UI/SpaceMenuTitle',
            'UI/Settings/AirTrafficControlView', 'UI/Settings/AirTrafficControlRouteField' |
            ForEach-Object { Join-Path $repo "Sources/Cra/$_.swift" })
        $airTrafficSources += Join-Path $PSScriptRoot 'Tests/AirTrafficControl/main.swift'
        $airTrafficProof = Join-Path $appOutput 'CraAirTrafficControlTests.exe'
        & $swift @common -I $menuSupport -whole-module-optimization -emit-executable -module-name CraAirTrafficControlTests `
            -o $airTrafficProof @airTrafficSources @coreArguments @objects @frameworkObjects $menuSupportObject @system
        Copy-CraSwiftRuntime $swift $airTrafficProof $appOutput
        Write-Host "Built $airTrafficProof from the original Links control and Air Traffic Control sheet."

        $downloadSources = @('App/CraCoreExports', 'Perf/Perf', 'Services/CraLog', 'Services/Persistence',
            'Services/DownloadHistory' | ForEach-Object { Join-Path $repo "Sources/Cra/$_.swift" })
        $downloadSources += (Join-Path $frameworks 'AppSupport/Exports.swift'),
            (Join-Path $PSScriptRoot 'Tests/DownloadActions/main.swift')
        $downloadProof = Join-Path $appOutput 'CraDownloadActionsTests.exe'
        & $swift @common -whole-module-optimization -emit-executable -module-name CraDownloadActionsTests `
            -o $downloadProof @downloadSources @coreArguments (Join-Path $work 'CraCEF.obj') @objects @frameworkObjects @system
        Copy-CraSwiftRuntime $swift $downloadProof $appOutput
        Write-Host "Built $downloadProof with the original download history and the Windows Recycle Bin."

        $accessibilityClient = Join-Path $appOutput 'CraLinksAccessibilityClient.exe'
        $accessibilitySource = Join-Path $PSScriptRoot 'Tests/LinksPane/AccessibilityClient.cpp'
        $accessibilityObject = Join-Path $work 'AccessibilityClient.obj'
        & $cl /nologo /MD /EHsc /std:c++17 /utf-8 "/Fo$accessibilityObject" "/Fe$accessibilityClient" `
            $accessibilitySource user32.lib uuid.lib /link /SUBSYSTEM:WINDOWS /ENTRY:wmainCRTStartup
        $linksPaneSources = @('App/CraCoreExports', 'App/KeyBindings', 'Services/Persistence', 'Services/CraLog', 'Services/InstalledApps',
            'Perf/Perf', 'UI/Colors', 'UI/SpaceMenuTitle', 'UI/Settings/LinksPane', 'UI/Settings/LinksHero',
            'UI/Settings/SettingsScallopedBand', 'UI/Settings/SettingsKit', 'UI/Settings/AirTrafficControlView',
            'UI/Settings/AirTrafficControlRouteField', 'UI/Settings/InstalledAppsView', 'UI/Settings/LinkHandlersView',
            'UI/Settings/Pictures/SettingsArt', 'UI/Settings/Pictures/LinksPictures' |
            ForEach-Object { Join-Path $repo "Sources/Cra/$_.swift" })
        $linksPaneSources += Join-Path $PSScriptRoot 'Tests/LinksPane/main.swift'
        $linksPaneProof = Join-Path $appOutput 'CraLinksPaneTests.exe'
        & $swift @common -whole-module-optimization -emit-executable -module-name CraLinksPaneTests `
            -o $linksPaneProof @linksPaneSources @coreArguments (Join-Path $work 'CraCEF.obj') @objects @frameworkObjects @system
        Copy-CraSwiftRuntime $swift $linksPaneProof $appOutput
        Write-Host "Built $linksPaneProof from the original Links settings pane and its sheets."

        $angularGradientSources = @('App/CraCoreExports', 'UI/Colors', 'UI/Settings/Pictures/SettingsArt',
            'UI/Settings/Pictures/FavoriteLogoOutlineArt' | ForEach-Object { Join-Path $repo "Sources/Cra/$_.swift" })
        $angularGradientSources += Join-Path $PSScriptRoot 'Tests/AngularGradient/main.swift'
        $angularGradientProof = Join-Path $appOutput 'CraAngularGradientTests.exe'
        & $swift @common -whole-module-optimization -emit-executable -module-name CraAngularGradientTests `
            -o $angularGradientProof @angularGradientSources @coreArguments @objects @frameworkObjects @system
        Copy-CraSwiftRuntime $swift $angularGradientProof $appOutput
        Write-Host "Built $angularGradientProof from the original Settings favorite logo outline."

        $settingsEffectsSources = @('App/CraCoreExports', 'UI/Colors', 'UI/SpacePalette',
            'UI/Settings/Pictures/SettingsArt', 'UI/Settings/Pictures/SettingsPictures', 'UI/Settings/Pictures/AgentsPictures' |
            ForEach-Object { Join-Path $repo "Sources/Cra/$_.swift" })
        $settingsEffectsSources += Join-Path $PSScriptRoot 'Tests/SettingsEffects/main.swift'
        $settingsEffectsProof = Join-Path $appOutput 'CraSettingsEffectsTests.exe'
        & $swift @common -whole-module-optimization -emit-executable -module-name CraSettingsEffectsTests `
            -o $settingsEffectsProof @settingsEffectsSources @coreArguments @objects @frameworkObjects @system
        Copy-CraSwiftRuntime $swift $settingsEffectsProof $appOutput
        Write-Host "Built $settingsEffectsProof from the original Settings and Agents illustrations."

        $rotationSources = @('App/CraCoreExports', 'UI/Colors', 'UI/Settings/SettingsScallopedBand',
            'UI/Settings/Pictures/SettingsArt', 'UI/Settings/Pictures/AgentsPictures', 'UI/Settings/Pictures/AgentsBanner' |
            ForEach-Object { Join-Path $repo "Sources/Cra/$_.swift" })
        $rotationSources += Join-Path $PSScriptRoot 'Tests/SwiftUIRotation/main.swift'
        $rotationProof = Join-Path $appOutput 'CraSwiftUIRotationTests.exe'
        & $swift @common -whole-module-optimization -emit-executable -module-name CraSwiftUIRotationTests `
            -o $rotationProof @rotationSources @coreArguments @objects @frameworkObjects @system
        Copy-CraSwiftRuntime $swift $rotationProof $appOutput
        Write-Host "Built $rotationProof from the original Settings Agents banner."

        $dragSources = @('UI/Boosts/BoostPanelDrag', 'UI/Windows/GrainDialDrag' |
            ForEach-Object { Join-Path $repo "Sources/Cra/$_.swift" })
        $dragSources += Join-Path $PSScriptRoot 'Tests/SwiftUIDrag/main.swift'
        $dragProof = Join-Path $appOutput 'CraSwiftUIDragTests.exe'
        & $swift @common -whole-module-optimization -emit-executable -module-name CraSwiftUIDragTests `
            -o $dragProof @dragSources @coreArguments @objects @frameworkObjects @system
        Copy-CraSwiftRuntime $swift $dragProof $appOutput
        Write-Host "Built $dragProof with the original Boost panel and grain dial gesture handlers."
    }

    $linksHeroSources = @(
        (Join-Path $repo 'Sources/Cra/UI/Settings/LinksHero.swift')
        (Join-Path $repo 'Sources/Cra/UI/Settings/SettingsScallopedBand.swift')
        (Join-Path $PSScriptRoot 'Tests/LinksHero/main.swift')
    )
    $linksHeroProof = Join-Path $appOutput 'CraLinksHeroTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraLinksHeroTests `
        -o $linksHeroProof @linksHeroSources @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $linksHeroProof $appOutput
    Write-Host "Built $linksHeroProof from the original Links settings illustration."

    $libraryViews = @('LibraryGlyphView', 'LibraryRailIconView' | ForEach-Object {
        $view = Join-Path $repo "Sources/Cra/UI/Sidebar/$_.swift"
        $generatedView = Join-Path $work "$_.windows.swift"
        & $translator $view $generatedView
        $generatedView
    })
    $librarySources = @('ArcThemeData', 'LibraryGlyphMotion', 'LibraryRailIcons', 'LibraryWidth', 'SpaceTheme', 'ThemeTones' |
        ForEach-Object { Join-Path $repo "Packages/CraCore/Sources/CraCore/$_.swift" })
    $librarySources += $libraryViews
    $librarySources += Join-Path $PSScriptRoot 'Tests/LibraryAnimation/main.swift'
    $libraryTest = Join-Path $appOutput 'CraLibraryAnimationTests.exe'
    $builtLibraryTest = Join-Path $work 'CraLibraryAnimationTests.exe'
    & $swift @common -I $support -whole-module-optimization -emit-executable -module-name CraLibraryAnimationTests -o $builtLibraryTest `
        @librarySources @objects @frameworkObjects @system
    Copy-Item -LiteralPath $builtLibraryTest -Destination $libraryTest -Force
    Copy-CraSwiftRuntime $swift $libraryTest $appOutput
    Write-Host "Built $libraryTest with typed display links from the original Cra Library views."

    $findSource = @('FindBarView', 'FindBarPanel', 'OverlayState', 'ClosureButton', 'MaterialCardView' |
        ForEach-Object { Join-Path $repo "Sources/Cra/UI/$_.swift" })
    $findSource += Join-Path $PSScriptRoot 'Tests/OriginalFindBar/main.swift'
    $findProof = Join-Path $appOutput 'CraOriginalFindBarTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraOriginalFindBarTests -o $findProof `
        @findSource @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $findProof $appOutput
    Write-Host "Built $findProof from the original Find panel and its native text editor."

    $nativePanelProof = Join-Path $appOutput 'CraNativePanelTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraNativePanelTests -o $nativePanelProof `
        (Join-Path $repo 'Sources/Cra/UI/FindBarPanel.swift') (Join-Path $PSScriptRoot 'Tests/NativePanels/main.swift') `
        @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $nativePanelProof $appOutput
    Write-Host "Built $nativePanelProof from the original Find panel and native window ordering checks."

    $commandWork = Join-Path $work 'command-editor'
    $null = New-Item -ItemType Directory -Path $commandWork -Force
    $commandCore = @('SidebarAddressPanel', 'CommandBarSelectionKeys', 'KeyChord', 'TypingUndoSteps',
        'ChromePageAddress', 'IDNDisplay', 'FaviconInk', 'CommandBarSpaceRow', 'CommandBarShadow', 'ScrollGestureAxis', 'ToolbarAutoHide' |
        ForEach-Object { Join-Path $repo "Packages/CraCore/Sources/CraCore/$_.swift" })
    $commandCoreObject = Join-Path $commandWork 'CraCore.obj'
    & $swift @common -parse-as-library -static -whole-module-optimization -emit-object -emit-module -module-name CraCore `
        -emit-module-path (Join-Path $commandWork 'CraCore.swiftmodule') -o $commandCoreObject @commandCore
    $commandSource = @('CommandTextField', 'FieldEditorSelection', 'FieldTypingUndo' |
        ForEach-Object { Join-Path $repo "Sources/Cra/UI/CommandBar/$_.swift" })
    $commandSource += Join-Path $PSScriptRoot 'Tests/OriginalCommandEditor/main.swift'
    $commandProof = Join-Path $appOutput 'CraOriginalCommandEditorTests.exe'
    & $swift -I $commandWork @common -whole-module-optimization -emit-executable -module-name CraOriginalCommandEditorTests `
        -o $commandProof @commandSource $commandCoreObject @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $commandProof $appOutput
    Write-Host "Built $commandProof from the original Command field and typing history."

    $commandRows = @('UI/CommandBar/CommandBarRowView', 'Services/Suggestion', 'UI/Sidebar/List/SidebarText' |
        ForEach-Object { Join-Path $repo "Sources/Cra/$_.swift" })
    $commandRows += Join-Path $PSScriptRoot 'Tests/OriginalCommandRows/main.swift'
    $rowsProof = Join-Path $appOutput 'CraOriginalCommandRowsTests.exe'
    & $swift -I $commandWork @common -whole-module-optimization -emit-executable -module-name CraOriginalCommandRowsTests `
        -o $rowsProof @commandRows $commandCoreObject @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $rowsProof $appOutput
    Write-Host "Built $rowsProof from the original Command suggestion rows."

    $shapeSource = Join-Path $repo 'Sources/Cra/UI/CommandBar/CommandBarPanelShape.swift'
    $shapeTest = Join-Path $PSScriptRoot 'Tests/CommandBarLayers/main.swift'
    $shapeProof = Join-Path $appOutput 'CraCommandBarLayersTests.exe'
    & $swift -I $commandWork @common -whole-module-optimization -emit-executable -module-name CraCommandBarLayersTests `
        -o $shapeProof $shapeSource $shapeTest $commandCoreObject @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $shapeProof $appOutput
    Write-Host "Built $shapeProof for the original Command palette mask, border and shadow."

    $sidebarScrollSource = @('SidebarListScrollView', 'SidebarScroller' |
        ForEach-Object { Join-Path $repo "Sources/Cra/UI/Sidebar/List/$_.swift" })
    $sidebarScrollSource += Join-Path $PSScriptRoot 'Tests/SidebarScrolling/main.swift'
    $sidebarScrollProof = Join-Path $appOutput 'CraSidebarScrollingTests.exe'
    & $swift -I $commandWork @common -whole-module-optimization -emit-executable -module-name CraSidebarScrollingTests `
        -o $sidebarScrollProof @sidebarScrollSource $commandCoreObject @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $sidebarScrollProof $appOutput
    Write-Host "Built $sidebarScrollProof from the original sidebar scroll views."

    $findMotion = Join-Path $repo 'Sources/Cra/UI/Windows/FindPanelMotion.swift'
    $animationTest = Join-Path $PSScriptRoot 'Tests/WindowAnimation/main.swift'
    $animationProof = Join-Path $appOutput 'CraWindowAnimationTests.exe'
    & $swift -I $commandWork @common -whole-module-optimization -emit-executable -module-name CraWindowAnimationTests `
        -o $animationProof $findMotion $animationTest $commandCoreObject @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $animationProof $appOutput
    Write-Host "Built $animationProof from the original Find panel motion."

    $pageReveal = Join-Path $repo 'Sources/Cra/UI/Windows/PageRevealMotion.swift'
    $menuMotion = Join-Path $repo 'Sources/Cra/UI/Sidebar/ArcMenuMotion.swift'
    $transactionTest = Join-Path $PSScriptRoot 'Tests/LayerTransactions/main.swift'
    $transactionProof = Join-Path $appOutput 'CraLayerTransactionTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraLayerTransactionTests `
        -o $transactionProof $pageReveal $menuMotion $transactionTest @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $transactionProof $appOutput
    Write-Host "Built $transactionProof from the original page reveal motion."

    $splitDropRegion = Join-Path $repo 'Sources/Cra/UI/SplitView/SplitDropRegionView.swift'
    $viewFrameTest = Join-Path $PSScriptRoot 'Tests/ViewFrameAnimation/main.swift'
    $viewFrameProof = Join-Path $appOutput 'CraViewFrameAnimationTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraViewFrameAnimationTests `
        -o $viewFrameProof $splitDropRegion $viewFrameTest @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $viewFrameProof $appOutput
    Write-Host "Built $viewFrameProof from the original split drop region."

    $coverSource = Join-Path $repo 'Sources/Cra/UI/Sidebar/NowPlayingCoverView.swift'
    $bitmapTest = Join-Path $PSScriptRoot 'Tests/LayerBitmap/main.swift'
    $bitmapProof = Join-Path $appOutput 'CraLayerBitmapTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraLayerBitmapTests `
        -o $bitmapProof $coverSource $bitmapTest @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $bitmapProof $appOutput
    Write-Host "Built $bitmapProof from the original Now Playing cover."

    $cardShadow = Join-Path $repo 'Sources/Cra/UI/SplitView/CardShadowView.swift'
    $cardShadowTest = Join-Path $PSScriptRoot 'Tests/CardShadow/main.swift'
    $cardShadowProof = Join-Path $appOutput 'CraCardShadowTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraCardShadowTests `
        -o $cardShadowProof $cardShadow $cardShadowTest @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $cardShadowProof $appOutput
    Write-Host "Built $cardShadowProof from the original pane-card shadow."

    $linkSummaryLayout = Join-Path $repo 'Packages/CraCore/Sources/CraCore/LinkSummaryCard.swift'
    $linkSummaryShadow = Join-Path $repo 'Sources/Cra/UI/LinkSummaryShellView.swift'
    $layerShadowTest = Join-Path $PSScriptRoot 'Tests/LayerShadow/main.swift'
    $layerShadowProof = Join-Path $appOutput 'CraLayerShadowTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraLayerShadowTests `
        -o $layerShadowProof $linkSummaryLayout $linkSummaryShadow $layerShadowTest @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $layerShadowProof $appOutput
    Write-Host "Built $layerShadowProof from the original link preview shell."

    $sidebarPlusMark = Join-Path $repo 'Sources/Cra/UI/Sidebar/SidebarPlusMark.swift'
    $layerTransformTest = Join-Path $PSScriptRoot 'Tests/LayerTransforms/main.swift'
    $layerTransformProof = Join-Path $appOutput 'CraLayerTransformTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraLayerTransformTests `
        -o $layerTransformProof $sidebarPlusMark $layerTransformTest @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $layerTransformProof $appOutput
    Write-Host "Built $layerTransformProof from the original animated sidebar mark."

    $loadingIndicatorModel = Join-Path $repo 'Packages/CraCore/Sources/CraCore/LoadingIndicator.swift'
    $loadingIndicatorView = Join-Path $repo 'Sources/Cra/UI/LoadingIndicatorView.swift'
    $loadingIndicatorTest = Join-Path $PSScriptRoot 'Tests/LoadingIndicator/main.swift'
    $loadingIndicatorProof = Join-Path $appOutput 'CraLoadingIndicatorTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraLoadingIndicatorTests `
        -o $loadingIndicatorProof $loadingIndicatorModel $loadingIndicatorView $loadingIndicatorTest @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $loadingIndicatorProof $appOutput
    Write-Host "Built $loadingIndicatorProof from the original loading indicator."

    $captureBubble = Join-Path $repo 'Sources/Cra/UI/Windows/CaptureBubble.swift'
    $gradientTest = Join-Path $PSScriptRoot 'Tests/GradientLayers/main.swift'
    $gradientProof = Join-Path $appOutput 'CraGradientLayerTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraGradientLayerTests `
        -o $gradientProof $captureBubble $gradientTest @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $gradientProof $appOutput
    Write-Host "Built $gradientProof from the original capture hint."

    $dialogScroll = Join-Path $repo 'Sources/Cra/UI/Windows/DialogScrollContent.swift'
    $representableTest = Join-Path $PSScriptRoot 'Tests/ViewRepresentable/main.swift'
    $representableProof = Join-Path $appOutput 'CraViewRepresentableTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraViewRepresentableTests `
        -o $representableProof $dialogScroll $representableTest @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $representableProof $appOutput
    Write-Host "Built $representableProof from the original dialog scroll content."

    $dialogExplanation = Join-Path $repo 'Sources/Cra/UI/Windows/DialogExplanation.swift'
    $dialogTextTest = Join-Path $PSScriptRoot 'Tests/DialogText/main.swift'
    $dialogTextProof = Join-Path $appOutput 'CraDialogTextTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraDialogTextTests `
        -o $dialogTextProof $dialogExplanation $dialogTextTest @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $dialogTextProof $appOutput
    Write-Host "Built $dialogTextProof from the original dialog explanation text."

    $editPinnedSources = @('App/CraCoreExports', 'UI/Colors', 'UI/Windows/DialogClick', 'UI/Windows/DialogComponents',
                           'UI/Windows/DialogExplanation', 'UI/Windows/EditPinnedURLDialog' |
                           ForEach-Object { Join-Path $repo "Sources/Cra/$_.swift" })
    $editPinnedSource = Join-Path $PSScriptRoot 'Tests/EditPinnedURL/main.swift'
    $editPinnedProof = Join-Path $appOutput 'CraEditPinnedURLTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraEditPinnedURLTests `
        -o $editPinnedProof $editPinnedSource @editPinnedSources @coreArguments @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $editPinnedProof $appOutput
    Write-Host "Built $editPinnedProof with the original Edit Pinned URL dialog."

    if ($FullCore) {
        $createProfileSources = @('App/CraCoreExports', 'UI/Colors', 'UI/SpacePalette', 'UI/SpaceBackgroundGradient', 'UI/Tuning',
            'UI/Windows/DialogClick', 'UI/Windows/DialogComponents', 'UI/Windows/DialogExplanation', 'UI/Windows/NewProfileDialog',
            'UI/Windows/ProfileSpacesStep', 'Perf/Perf', 'Services/SidebarStore', 'Services/SidebarIntegrity', 'Services/Persistence',
            'Services/Import/ArcImporterPreferences', 'Services/Import/SQLiteSnapshot', 'Services/CraLog', 'Services/Scheduler' |
            ForEach-Object { Join-Path $repo "Sources/Cra/$_.swift" })
        $createProfileSource = Join-Path $PSScriptRoot 'Tests/CreateProfile/main.swift'
        $createProfileProof = Join-Path $appOutput 'CraCreateProfileTests.exe'
        & $swift @common -whole-module-optimization -emit-executable -module-name CraCreateProfileTests `
            -o $createProfileProof $createProfileSource @createProfileSources @coreArguments @objects @frameworkObjects @system
        Copy-CraSwiftRuntime $swift $createProfileProof $appOutput
        Write-Host "Built $createProfileProof with the original profile dialogs and SidebarStore."
    }

    $pinnedTabsSources = @('ImportColors', 'ImportControls', 'PinnedTabsPage' |
        ForEach-Object { Join-Path $repo "Sources/Cra/UI/Onboarding/$_.swift" })
    $pinnedTabsSource = Join-Path $PSScriptRoot 'Tests/PinnedTabsPage/main.swift'
    $pinnedTabsProof = Join-Path $appOutput 'CraPinnedTabsPageTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraPinnedTabsPageTests `
        -o $pinnedTabsProof $pinnedTabsSource @pinnedTabsSources @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $pinnedTabsProof $appOutput
    Write-Host "Built $pinnedTabsProof from the original onboarding pinned tabs page."

    $progressSources = @('UI/Onboarding/ImportColors', 'UI/Onboarding/ImportControls', 'UI/Onboarding/ImportProgressHeader',
        'UI/Updates/UpdaterProgress' | ForEach-Object { Join-Path $repo "Sources/Cra/$_.swift" })
    $progressSource = Join-Path $PSScriptRoot 'Tests/StartupProgress/main.swift'
    $progressProof = Join-Path $appOutput 'CraStartupProgressTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraStartupProgressTests `
        -o $progressProof $progressSource @progressSources @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $progressProof $appOutput
    Write-Host "Built $progressProof from the original import and updater progress views."

    if ($FullCore) {
        $reportSources = @('App/CraCoreExports', 'UI/Onboarding/ImportColors', 'UI/Onboarding/ImportControls',
            'UI/Onboarding/CategoryTile', 'UI/Onboarding/SkippedList' |
            ForEach-Object { Join-Path $repo "Sources/Cra/$_.swift" })
        $reportSource = Join-Path $PSScriptRoot 'Tests/OnboardingPopover/main.swift'
        $reportProof = Join-Path $appOutput 'CraOnboardingPopoverTests.exe'
        & $swift @common -whole-module-optimization -emit-executable -module-name CraOnboardingPopoverTests `
            -o $reportProof $reportSource @reportSources @coreArguments @objects @frameworkObjects @system
        Copy-CraSwiftRuntime $swift $reportProof $appOutput
        Write-Host "Built $reportProof from the original onboarding report popover."
    }

    $settingsSearchContent = Join-Path $repo 'Sources/Cra/UI/Settings/SettingsSearchContent.swift'
    $swiftUIGroupTest = Join-Path $PSScriptRoot 'Tests/SwiftUIGroup/main.swift'
    $swiftUIGroupProof = Join-Path $appOutput 'CraSwiftUIGroupTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraSwiftUIGroupTests `
        -o $swiftUIGroupProof $settingsSearchContent $swiftUIGroupTest @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $swiftUIGroupProof $appOutput
    Write-Host "Built $swiftUIGroupProof from the original Settings search content."

    $neighbourTile = Join-Path $repo 'Sources/Cra/UI/Onboarding/NeighbourTile.swift'
    $swiftUIGradientTest = Join-Path $PSScriptRoot 'Tests/SwiftUILinearGradient/main.swift'
    $swiftUIGradientProof = Join-Path $appOutput 'CraSwiftUILinearGradientTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraSwiftUILinearGradientTests `
        -o $swiftUIGradientProof $neighbourTile $swiftUIGradientTest @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $swiftUIGradientProof $appOutput
    Write-Host "Built $swiftUIGradientProof from the original onboarding tile."

    $newSpaceSwipe = Join-Path $repo 'Packages/CraCore/Sources/CraCore/NewSpaceSwipe.swift'
    $newSpacePlus = Join-Path $repo 'Sources/Cra/UI/Sidebar/NewSpacePlusView.swift'
    $generatedNewSpace = Join-Path $work 'NewSpacePlusView.windows.swift'
    & $translator $newSpacePlus $generatedNewSpace
    $shapeStrokeTest = Join-Path $PSScriptRoot 'Tests/ShapeStroke/main.swift'
    $shapeStrokeProof = Join-Path $appOutput 'CraShapeStrokeTests.exe'
    & $swift @common -whole-module-optimization -emit-executable -module-name CraShapeStrokeTests `
        -o $shapeStrokeProof $newSpaceSwipe $generatedNewSpace $shapeStrokeTest @objects @frameworkObjects @system
    Copy-CraSwiftRuntime $swift $shapeStrokeProof $appOutput
    Write-Host "Built $shapeStrokeProof from the original sidebar overscroll view."

    $menuSource = Join-Path $repo 'Sources/Cra/UI/SiteControlCenterMenu.swift'
    $generatedMenu = Join-Path $work 'SiteControlCenterMenu.windows.swift'
    & $translator $menuSource $generatedMenu
    $menuSources = @('SiteMoreMenu', 'PageTranslation', 'ProtectedMedia', 'ProtectedVideos' | ForEach-Object {
        Join-Path $repo "Packages/CraCore/Sources/CraCore/$_.swift"
    })
    $menuSources += (Join-Path $frameworks 'FoundationSupport/Exports.swift'), (Join-Path $frameworks 'FoundationSupport/Cookies.swift')
    $menuSources += $generatedMenu, (Join-Path $repo 'Sources/Cra/UI/TranslateOptionsMenu.swift'), (Join-Path $menuCheck 'main.swift')
    $menuTest = Join-Path $appOutput 'CraMenuTests.exe'
    $builtMenuTest = Join-Path $work 'CraMenuTests.exe'
    & $swift @common -I $support -I $menuSupport -whole-module-optimization -emit-executable -module-name CraMenuTests -o $builtMenuTest `
        @menuSources @objects @frameworkObjects $menuSupportObject @system
    Copy-Item -LiteralPath $builtMenuTest -Destination $menuTest -Force
    Copy-CraSwiftRuntime $swift $menuTest $appOutput
    Write-Host "Built $menuTest from the original Site Control Center and Translate Options menus."
}
