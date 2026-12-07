#Requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $EngineDirectory,
    [Parameter(Mandatory)][string] $ScratchDirectory,
    [Parameter(Mandatory)][string] $DotnetExecutable,
    [Parameter(Mandatory)][string] $VelopackAssembly,
    [string] $VelopackArchive,
    [string] $TranslatorExecutable,
    [switch] $FullProduct,
    [string] $BaselineSourceRoot,
    [string] $BaselineEngineDirectory,
    [string] $SourceCommit,
    [string] $SourceRoot = (Join-Path $PSScriptRoot '../../..')
)

$ErrorActionPreference='Stop'
$PSNativeCommandUseErrorActionPreference=$true
$ProgressPreference='SilentlyContinue'
$source=(Get-Item -LiteralPath $SourceRoot).FullName
$windows=Join-Path $source 'windows'
$frameworks=Join-Path $windows 'Frameworks'
$base=Join-Path $windows 'Tests/HostedChromium'
$engine=(Get-Item -LiteralPath $EngineDirectory).FullName
$pins = @{}
if ($FullProduct) {
    if (!$BaselineSourceRoot -or !$BaselineEngineDirectory) {
        throw '-FullProduct requires a baseline source checkout and its compatible engine directory.'
    }
    $baseline=(Get-Item -LiteralPath $BaselineSourceRoot).FullName
    $baselineEngine=(Get-Item -LiteralPath $BaselineEngineDirectory).FullName
    foreach ($release in @(@{ Version = '0.0.101'; Checkout = $baseline }, @{ Version = '0.0.102'; Checkout = $source })) {
        $releaseWindows=Join-Path $release.Checkout 'windows'
        & python.exe (Join-Path $releaseWindows 'verify-upstream-sources.py') | Out-Host
        $pins[$release.Version]=(Get-Content -LiteralPath (Join-Path $releaseWindows 'upstream-source-commit.txt') -Raw).Trim()
    }
    if ($pins['0.0.101'] -ceq $pins['0.0.102']) {
        throw 'The baseline and replacement must use different upstream commits.'
    }
    try {
        & git -C $source merge-base --is-ancestor $pins['0.0.101'] $pins['0.0.102']
    } catch [System.Management.Automation.NativeCommandExitException] {
        throw 'The replacement checkout must include both upstream commits, with the baseline an ancestor of the replacement.'
    }
}
$parent=(Get-Item -LiteralPath $ScratchDirectory).FullName
$tag=[guid]::NewGuid().ToString('N')
$root=(New-Item -ItemType Directory -Path (Join-Path $parent "CraDisposableRelease-$tag")).FullName
$packageID="Cra.IsolatedUpgrade.$tag"
$dotnet=(Get-Item -LiteralPath $DotnetExecutable).FullName
$vpk=(Get-Item -LiteralPath $VelopackAssembly).FullName
$env:DOTNET_ROOT=Split-Path $dotnet -Parent
if ((& $dotnet $vpk --help | Out-String) -notmatch 'Velopack CLI 1\.2\.161\b') { throw 'The production component uses Velopack CLI 1.2.161.' }

. (Join-Path $windows 'SwiftToolchain.ps1')
. (Join-Path $windows 'NativeUpdateHost.ps1')
. (Join-Path $windows 'UpdateConfiguration.ps1')
. (Join-Path $windows 'ReleaseFeed.ps1')
$listener=[Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
try { $listener.Start(); $port=$listener.LocalEndpoint.Port } finally { $listener.Stop() }
Set-Content -LiteralPath (Join-Path $root 'port.txt') -Value $port
$signer=[Security.Cryptography.ECDsa]::Create([Security.Cryptography.ECCurve+NamedCurves]::nistP256)
try {
    $public=[Convert]::ToBase64String($signer.ExportSubjectPublicKeyInfo())
    $cached=Join-Path $root 'browser-build'
    $launcher=Join-Path $cached 'launcher'
    $work=(New-Item -ItemType Directory -Path (Join-Path $root 'updater-build')).FullName
    $productBuilds = @{}
    if ($FullProduct) {
        $releases = @(
            @{ Version = '0.0.101'; Checkout = $baseline; Engine = $baselineEngine }
            @{ Version = '0.0.102'; Checkout = $source; Engine = $engine }
        )
        foreach ($release in $releases) {
            $releaseWindows=Join-Path $release.Checkout 'windows'
            $binary=Join-Path $root "browser-build-$($release.Version)"
            $installerLauncher=Join-Path $binary 'launcher'
            # Use the translator shipped with each compatibility checkout.
            & (Join-Path $releaseWindows 'build.ps1') -BuildApplication -OutputDirectory $binary `
                -VelopackArchive $VelopackArchive -ReleaseBaseURL "https://127.0.0.1:$port/" -ReleasePackageID $packageID -ReleasePublicKey $public
            & (Join-Path $releaseWindows 'build-launcher.ps1') -OutputDirectory $installerLauncher -VelopackArchive $VelopackArchive
            & python.exe (Join-Path $releaseWindows 'verify-upstream-sources.py') | Out-Host
            $pin=(Get-Content -LiteralPath (Join-Path $releaseWindows 'upstream-source-commit.txt') -Raw).Trim()
            if ($pin -cne $pins[$release.Version]) { throw "The source pin for $($release.Version) changed during its build." }
            $application=Join-Path $binary 'app'
            $productBuilds[$release.Version]=@{
                Windows = $releaseWindows
                Engine = $release.Engine
                Launcher = (Join-Path $installerLauncher 'app')
                Application = $application
                Commit = $pin
                Hash = (Get-FileHash -LiteralPath (Join-Path $application 'CraApp.dll') -Algorithm SHA256).Hash
            }
        }
        $initial=$productBuilds['0.0.101']
        $replacement=$productBuilds['0.0.102']
        if ($initial.Hash -ceq $replacement.Hash) { throw 'The two upstream builds produced identical application binaries.' }
        @{
            initial = @{ commit = $initial.Commit; sha256 = $initial.Hash }
            replacement = @{ commit = $replacement.Commit; sha256 = $replacement.Hash }
        } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $root 'full-product')
    } else {
        & (Join-Path $base 'build.ps1') -SourceRoot $source -OutputDirectory $cached -VelopackArchive $VelopackArchive -TranslatorExecutable $TranslatorExecutable -SourceCommit $SourceCommit
        $swift=Find-CraSwiftCompiler
        $update=Build-CraNativeUpdateHost $work (Get-Command cl.exe).Source $VelopackArchive
        $fixture=Join-Path $work 'fixture'
        $python=(Get-Command python.exe -CommandType Application | Select-Object -First 1).Source
        & $python (Join-Path $PSScriptRoot 'project.py') $source $fixture
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Collaborators.swift'),(Join-Path $PSScriptRoot 'InstalledUpgrade.swift'),(Join-Path $PSScriptRoot 'RetainedState.swift') -Destination $fixture

        $configuration=Join-Path $work 'WindowsUpdateBuildConfiguration.swift'
        Write-CraUpdateConfiguration -Path $configuration -ReleaseBaseURL "https://127.0.0.1:$port/" -ReleasePackageID $packageID -ReleasePublicKey $public
        $flags=@('-target','x86_64-unknown-windows-msvc','-swift-version','5','-module-cache-path',(Join-Path $work 'module-cache'),'-I',$cached,'-I',$work,'-I',$update.Include)
        foreach ($name in 'WinHost','Darwin/SocketSupport','SwiftUI/Drawing/include','CoreGraphics/WindowsDrawing/include','AppKit/Drawing/include','FoundationSupport/LocaleSupport','UniformTypeIdentifiers/Native','CraCEF/Transport/include','CraCEF/HostedStartup') {
            $flags+= '-I',(Join-Path $frameworks $name)
        }
        $sparkleSources=@(Get-ChildItem -LiteralPath (Join-Path $frameworks 'Sparkle') -File -Filter '*.swift' | ForEach-Object FullName)
        $sparkle=Join-Path $work 'Sparkle.obj'
        & $swift @flags -parse-as-library -static -whole-module-optimization -emit-object -emit-module -module-name Sparkle `
            -emit-module-path (Join-Path $work 'Sparkle.swiftmodule') -o $sparkle @sparkleSources $configuration

        $inputs='windows/Tests/HostedChromium/main.swift','Sources/Cra/App/EngineFramework.swift','windows/Frameworks/FoundationSupport/Compatibility.swift',
            'Packages/CraCore/Sources/CraCore/EngineVersion.swift','windows/Frameworks/AppSupport/WindowsBrowserEntry.swift','windows/Frameworks/AppSupport/WindowsLaunchArguments.swift','windows/Frameworks/AppSupport/WindowsHostedPointer.swift',
            'Sources/Cra/Services/ChromiumQuitCancel.swift','Packages/CraCore/Sources/CraCore/DataFolderPath.swift',
            'windows/Frameworks/AppSupport/WindowsDataFolder.swift',
            'Sources/Cra/Services/Persistence.swift','Sources/Cra/Perf/Perf.swift','windows/Frameworks/FoundationSupport/LinkDetector.swift',
            'windows/Frameworks/Darwin/Clocks.swift','windows/Frameworks/Darwin/Files.swift','windows/Frameworks/Darwin/Runtime.swift' |
            ForEach-Object { Join-Path $source $_ }
        $inputs+=Join-Path $cached 'ChromiumLocale.windows.swift'
        $projected=@(Get-ChildItem -LiteralPath $fixture -Filter '*.swift' -File | ForEach-Object FullName)
        $objects=@(Get-ChildItem -LiteralPath $cached -Filter '*.obj' -File | ForEach-Object FullName)
        $libs='user32','gdi32','gdiplus','windowscodecs','msimg32','ole32','uuid','ntdll','ws2_32','shell32','icu','bcrypt','runtimeobject','advapi32','comctl32','winhttp' |
            ForEach-Object { '-Xlinker'; "$_.lib" }
        $component=(New-Item -ItemType Directory -Path (Join-Path $work 'component')).FullName
        $dll=Join-Path $component 'CraApp.dll'
        & $swift @flags -D CRA_INSTALLED_UPGRADE -parse-as-library -whole-module-optimization -emit-library -module-name CraHostedUpgradeFixture -o $dll @inputs @projected `
            @objects $sparkle $update.Objects @libs -Xlinker $update.Library -Xlinker /EXPORT:CraStartWindowsBrowser
        if (!((& dumpbin.exe /nologo /exports $dll) -match '\sCraStartWindowsBrowser\s*$')) { throw 'Component lacks the production startup export.' }
    }

    foreach ($version in '0.0.101','0.0.102') {
        $application=Join-Path $root "app-$version"
        $build = if ($FullProduct) { $productBuilds[$version] } else {
            @{ Windows = $windows; Engine = $engine; Launcher = (Join-Path $launcher 'app'); Application = $component }
        }
        & (Join-Path $build.Windows 'stage-application.ps1') -EngineDirectory $build.Engine -LauncherDirectory $build.Launcher `
            -ApplicationDirectory $build.Application -OutputDirectory $application -Version $version
        $metadata=Join-Path $application 'Info.plist'
        (Get-Content -LiteralPath $metadata -Raw).Replace('dk.kildahl.cra',$packageID) | Set-Content -LiteralPath $metadata -Encoding utf8NoBOM
        $release=Join-Path $root "release-$version"
        & $dotnet $vpk --legacyConsole --skip-updates pack --packId $packageID --packTitle 'Cra disposable upgrade test' --packVersion $version `
            --packDir $application --mainExe Cra.exe --runtime win-x64 --channel win-x64 --noPortable --delta None --outputDir $release --shortcuts None
        $secret=$signer.ExportPkcs8PrivateKey()
        $originalFeedKey=$env:CRA_WINDOWS_FEED_PRIVATE_KEY
        try {
            $env:CRA_WINDOWS_FEED_PRIVATE_KEY=[Convert]::ToBase64String($secret)
            $null=Write-CraSignedReleaseFeed -Directory $release -PackageID $packageID -Version $version -Channel win-x64 -PublicKey $public
        } finally {
            $env:CRA_WINDOWS_FEED_PRIVATE_KEY=$originalFeedKey
            [Array]::Clear($secret,0,$secret.Length)
        }
    }
} finally { $signer.Dispose() }

$client=(New-Item -ItemType Directory -Path (Join-Path $root 'client')).FullName
$setup=(New-Item -ItemType Directory -Path (Join-Path $root 'setup')).FullName
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'account-client.ps1') -Destination $client
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'account-host.ps1') -Destination $setup
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'update-feed.py'), (Join-Path $base 'fixture.py') -Destination $root
$browserRunner=Get-Content -LiteralPath (Join-Path $base 'run.ps1') -Raw
$rendererCheck=[regex]::Match($browserRunner, "(?ms)^Add-Type -TypeDefinition @'.*?^'@\r?$")
if (!$rendererCheck.Success) { throw 'Cannot identify the hosted browser renderer and focus checks.' }
$upgradeRunner=Get-Content -LiteralPath (Join-Path $PSScriptRoot 'run-installed.ps1') -Raw
$nativeChecks=$rendererCheck.Value
if ($FullProduct) {
    # The normal Cra title may follow the selected tab. The HWND must still
    # have our native class and belong to the installed browser process.
    $nativeChecks=$nativeChecks.Replace('"Cra hosted Chromium component verification"', 'null')
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'product-retention.ps1') -Destination $client
}
$upgradeRunner.Replace('# CRA_SHARED_RENDERER_CHECKS',$nativeChecks) |
    Set-Content -LiteralPath (Join-Path $client 'run-installed.ps1') -Encoding utf8NoBOM
$tls=Join-Path $root 'tls'
& (Join-Path $PSScriptRoot 'new-tls-fixture.ps1') -OutputDirectory $tls
Copy-Item -LiteralPath (Join-Path $tls 'test-root.cer') -Destination $client
$acl=Get-Acl -LiteralPath $tls
$acl.SetAccessRuleProtection($true,$false)
$owner=[Security.Principal.WindowsIdentity]::GetCurrent().User
$acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($owner,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
Set-Acl -LiteralPath $tls -AclObject $acl
Write-Host "Prepared the isolated upgrade gate at $root."
