#requires -Version 5.1
[CmdletBinding(DefaultParameterSetName = 'Build')]
param(
    [switch] $RequireSharedCore,
    [switch] $SwiftWinUI,
    [switch] $RequireRuntimeInstall,
    [Parameter(ParameterSetName = 'Build')]
    [string] $CoreDirectory,
    [Parameter(ParameterSetName = 'Build')]
    [switch] $SkipSharedCore,
    [Parameter(ParameterSetName = 'Prebuilt', Mandatory)]
    [string] $OldReleaseDirectory,
    [Parameter(ParameterSetName = 'Prebuilt', Mandatory)]
    [string] $NewReleaseDirectory
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$prebuilt = $PSCmdlet.ParameterSetName -eq 'Prebuilt'
$id = if ($prebuilt) { 'Cra.UpdateTest.Prebuilt' } else { "Cra.UpdateTest.$PID" }
$temp = Join-Path ([IO.Path]::GetTempPath()) $id
$old = Join-Path $temp 'old'
$next = Join-Path $temp 'next'
$profile = Join-Path $temp 'profile'
$install = Join-Path $env:LOCALAPPDATA $id
$exe = Join-Path $install 'current/Cra.exe'
$versionManifest = Join-Path $install 'current/sq.version'
$updateExe = Join-Path $install 'Update.exe'
$packageScript = Join-Path $PSScriptRoot 'package-windows.ps1'

if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or (Test-Path $temp) -or (Test-Path $install)) {
    throw 'The update test requires Windows and a fresh test installation directory.'
}
if (!$prebuilt -and $PSVersionTable.PSVersion -lt [version] '7.4') {
    throw 'Building the test releases requires PowerShell 7.4 or later.'
}
if ($SwiftWinUI -and ($CoreDirectory -or $SkipSharedCore)) {
    throw 'Swift WinUI packages compile CraCore directly.'
}
if ($RequireRuntimeInstall -and !$SwiftWinUI) {
    throw 'Windows App Runtime provisioning applies to the native WinUI installation.'
}

function Get-CompatibleRuntime {
    $runtime = Get-Content -LiteralPath (Join-Path $PSScriptRoot '../windows/Swift/WinRT/runtime.json') -Raw | ConvertFrom-Json
    $minimum = [version] ($runtime.version + '.0')
    Get-AppxPackage -Name 'Microsoft.WindowsAppRuntime.2' |
        Where-Object { $_.Architecture -eq 'X64' -and [version] $_.Version -ge $minimum } |
        Select-Object -First 1
}

function Wait-For([string] $What, [scriptblock] $Condition, [int] $Seconds = 60) {
    $deadline = [DateTime]::UtcNow.AddSeconds($Seconds)
    while ([DateTime]::UtcNow -lt $deadline) {
        if (& $Condition) { return }
        Start-Sleep -Milliseconds 250
    }
    throw "Timed out waiting for $What."
}

function Start-WithArguments([string] $Program, [string[]] $Arguments) {
    $commandLine = @($Arguments | ForEach-Object { '"{0}"' -f $_ })
    Start-Process -FilePath $Program -ArgumentList $commandLine -PassThru
}

function Close-Browser($Process) {
    Wait-For 'Cra to receive the window close request' {
        $Process.Refresh()
        if ($Process.HasExited) { throw "Cra exited early with code $($Process.ExitCode)." }
        $Process.CloseMainWindow()
    }
    if (!$Process.WaitForExit(30000) -or $Process.ExitCode -ne 0) {
        throw 'Cra did not exit cleanly.'
    }
}

function Test-InstalledVersion([string] $Version) {
    if (!$SwiftWinUI) {
        return (Get-Item -LiteralPath $exe -ErrorAction SilentlyContinue).VersionInfo.FileVersion -eq "$Version.0"
    }
    if (!(Test-Path -LiteralPath $versionManifest -PathType Leaf)) { return $false }
    try {
        return ([xml] (Get-Content -LiteralPath $versionManifest -Raw)).package.metadata.version -eq $Version
    } catch {
        return $false
    }
}

function Confirm-SavedSidebar([string] $Path, [string] $SpaceId, [string] $TabId) {
    $state = Get-Content -LiteralPath $Path -Raw | ConvertFrom-Json
    $space = $state.spaces | Where-Object id -eq $SpaceId
    if ($SwiftWinUI) {
        $tab = $state.items | Where-Object id -eq $TabId
        if ($space.title -ne 'Work' -or $tab.parentID -ne '40000000-0000-0000-0000-000000000002' -or
            $tab.data.tab._0.savedURL -ne 'https://example.org/pinned-home') {
            throw 'Cra did not preserve the migrated Space, nested pinned tab and home URL.'
        }
        return
    }
    $tab = $space.tabs | Where-Object id -eq $TabId
    if ($state.currentSpace -ne $SpaceId -or $state.searchEngine -ne 'duckduckgo' -or
        $space.name -ne 'Upgrade workspace' -or $space.selected -ne $TabId -or
        $tab.name -ne 'Saved pin' -or $tab.group -ne 1 -or $tab.home -ne 'about:blank') {
        throw 'Cra did not preserve the saved Space, pinned tab, and search setting.'
    }
}

$port = 8766
if (!$prebuilt) {
    $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
    $listener.Start()
    $port = $listener.LocalEndpoint.Port
    $listener.Stop()
}
$baseUrl = "http://127.0.0.1:$port/"
$log = Join-Path $temp 'feed.log'
$feedStop = Join-Path $temp 'feed.stop'
$browserFixtureName = 'CraBrowserFixture.html'
$savedKey = $env:CRA_WINDOWS_UPDATE_KEY
New-Item -ItemType Directory -Path $temp, $profile | Out-Null
try {
    if ($prebuilt) {
        Copy-Item -LiteralPath (Resolve-Path -LiteralPath $OldReleaseDirectory) -Destination $old -Recurse
        Copy-Item -LiteralPath (Resolve-Path -LiteralPath $NewReleaseDirectory) -Destination $next -Recurse
    } else {
        $key = [Security.Cryptography.ECDsa]::Create([Security.Cryptography.ECCurve+NamedCurves]::nistP256)
        $env:CRA_WINDOWS_UPDATE_KEY = [Convert]::ToBase64String($key.ExportPkcs8PrivateKey())
        $key.Dispose()
        if (!$CoreDirectory -and !$SkipSharedCore -and !$SwiftWinUI) {
            & (Join-Path $PSScriptRoot 'build-windows-core.ps1') -OutputDirectory $temp
            $CoreDirectory = Join-Path $temp 'Core'
        }
        $options = @{
            UpdateBaseUrl = $baseUrl
            PackageId = $id
            PackageTitle = "Cra Update Test $PID"
            CoreDirectory = $CoreDirectory
            SkipSharedCore = $SkipSharedCore
            SwiftWinUI = $SwiftWinUI
        }
        & $packageScript @options -Version 0.0.1 -OutputDirectory $old
        & $packageScript @options -Version 0.0.2 -OutputDirectory $next
    }

    $feedName = 'Cra-updates-win-x64.json'
    $feedPath = Join-Path $next $feedName
    $signedFeed = Get-Content -LiteralPath $feedPath -Raw
    $envelope = $signedFeed | ConvertFrom-Json
    $signature = [Convert]::FromBase64String($envelope.signature)
    $signature[-1] = $signature[-1] -bxor 1
    $envelope.signature = [Convert]::ToBase64String($signature)
    [IO.File]::WriteAllText($feedPath, ($envelope | ConvertTo-Json -Compress))

    if ($SwiftWinUI) {
        '<!doctype html><title>Cra Swift Fixture</title><h1>Browser rendering fixture</h1>' |
            Set-Content -LiteralPath (Join-Path $next $browserFixtureName) -Encoding UTF8
    }
    # Serve the signed feed, installer payload and one browser fixture, on loopback.
    $server = Start-Job -ArgumentList $port, $next, $log, $feedStop, $browserFixtureName -ScriptBlock {
        param($port, $root, $log, $feedStop, $browserFixtureName)
        $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, $port)
        $listener.Start()
        try {
            Set-Content -LiteralPath $log -Value 'Feed ready'
            while (!(Test-Path -LiteralPath $feedStop)) {
                if (!$listener.Pending()) {
                    Start-Sleep -Milliseconds 50
                    continue
                }
                $connection = $listener.AcceptTcpClient()
                try {
                    $connection.ReceiveTimeout = 5000
                    $connection.SendTimeout = 30000
                    $stream = $connection.GetStream()
                    $reader = [IO.StreamReader]::new($stream)
                    $request = $reader.ReadLine()
                    while ($reader.ReadLine()) { }
                    $fileName = if ($request -match '^GET /(Cra[A-Za-z0-9._-]+\.(json|nupkg)) HTTP/1\.[01]$') {
                        $Matches[1]
                    } elseif ($request -match "^GET /$([regex]::Escape($browserFixtureName)) HTTP/1\.[01]$") {
                        $browserFixtureName
                    }
                    if ($fileName) {
                        $file = Join-Path $root $fileName
                        if (Test-Path -LiteralPath $file -PathType Leaf) {
                            $body = [IO.File]::OpenRead($file)
                            try {
                                Add-Content -LiteralPath $log -Value $request
                                $type = if ($fileName -eq $browserFixtureName) { 'text/html; charset=utf-8' } else { 'application/octet-stream' }
                                $headers = "HTTP/1.1 200 OK`r`nContent-Type: $type`r`nContent-Length: $($body.Length)`r`nConnection: close`r`n`r`n"
                                $bytes = [Text.Encoding]::ASCII.GetBytes($headers)
                                $stream.Write($bytes, 0, $bytes.Length)
                                $body.CopyTo($stream)
                            } finally {
                                $body.Dispose()
                            }
                        }
                    }
                } catch [IO.IOException] {
                    # A closing browser can cancel a request.
                } finally {
                    $connection.Dispose()
                }
            }
        } finally {
            $listener.Stop()
        }
    }
    Wait-For 'the local update feed to start' { Test-Path -LiteralPath $log }

    if ($RequireRuntimeInstall -and (Get-CompatibleRuntime)) {
        throw 'The installer runtime test requires Windows without the compatible App Runtime already registered.'
    }
    $installer = Start-WithArguments (Join-Path $old 'Cra-Windows-x64-Setup.exe') @('--silent', '--installto', $install)
    if (!$installer.WaitForExit(120000) -or $installer.ExitCode -ne 0) {
        throw 'The old Cra installer failed.'
    }
    if (!(Test-InstalledVersion '0.0.1')) {
        throw 'The old Cra installer did not install version 0.0.1.'
    }

    if ($SwiftWinUI) {
        $repo = Split-Path $PSScriptRoot -Parent
        $sourceFixture = Join-Path $repo 'Tests/Fixtures/Windows/PreviewSidebar.json'
        $fixture = Get-Content -LiteralPath $sourceFixture -Raw | ConvertFrom-Json
        foreach ($tab in $fixture.spaces.tabs) {
            $tab.url = 'about:blank'
            $tab.lastActive = [DateTimeOffset]::UtcNow.ToString('o')
        }
        [IO.File]::WriteAllText((Join-Path $profile 'windows-sidebar.json'), ($fixture | ConvertTo-Json -Depth 16))
        $sidebarPath = Join-Path $profile 'sidebar.json'
        $spaceId = '10000000-0000-0000-0000-000000000002'
        $tabId = '30000000-0000-0000-0000-000000000004'
        $initialSave = [DateTime]::MinValue
    } else {
        $sidebarPath = Join-Path $profile 'windows-sidebar.json'
        $spaceId = [guid]::NewGuid().ToString()
        $tabId = [guid]::NewGuid().ToString()
        $sidebar = @{
            currentSpace = $spaceId
            searchEngine = 'duckduckgo'
            spaces = @(@{
                id = $spaceId
                name = 'Upgrade workspace'
                selected = $tabId
                tabs = @(@{
                    id = $tabId
                    name = 'Saved pin'
                    group = 1
                    url = 'about:blank'
                    home = 'about:blank'
                })
            })
        }
        [IO.File]::WriteAllText($sidebarPath, ($sidebar | ConvertTo-Json -Depth 8))
        $initialSave = (Get-Item -LiteralPath $sidebarPath).LastWriteTimeUtc
    }
    $targetPackage = Get-ChildItem -LiteralPath $next -Filter '*.nupkg' | Select-Object -First 1
    $packagePath = Join-Path $install "packages/$($targetPackage.Name)"
    $app = Start-WithArguments $exe @('--data-root', $profile)
    if ($RequireRuntimeInstall) {
        Wait-For 'installed Cra to provision Windows App Runtime' { Get-CompatibleRuntime } -Seconds 360
        Write-Host "Installed Cra provisioned Windows App Runtime $((Get-CompatibleRuntime).Version) on first launch."
    }
    Wait-For 'Cra to request the tampered manifest' {
        (Get-Content -LiteralPath $log -Raw).Contains("GET /$feedName")
    }
    Start-Sleep -Seconds 3
    Close-Browser $app
    if (Test-Path -LiteralPath $packagePath) {
        throw 'Cra accepted a tampered update manifest.'
    }
    if ((Get-Content -LiteralPath $log -Raw).Contains("GET /$($targetPackage.Name)")) {
        throw 'Cra requested an update package before authenticating its manifest.'
    }

    [IO.File]::WriteAllText($feedPath, $signedFeed)
    $app = Start-WithArguments $exe @('--data-root', $profile)
    Wait-For 'Cra to download and validate the signed update' { Test-Path -LiteralPath $packagePath }
    if ((Get-FileHash -LiteralPath $packagePath).Hash -ne (Get-FileHash -LiteralPath $targetPackage.FullName).Hash) {
        throw 'The downloaded package differs from the signed update.'
    }
    Close-Browser $app
    $oldSave = (Get-Item -LiteralPath $sidebarPath).LastWriteTimeUtc
    if ($oldSave -le $initialSave) { throw 'The old browser did not load and save the sidebar fixture.' }
    Confirm-SavedSidebar $sidebarPath $spaceId $tabId
    Wait-For 'Cra 0.0.2 to replace the old installation' { Test-InstalledVersion '0.0.2' }
    Wait-For 'the installer to finish applying the update' {
        !(Get-Process -Name Update -ErrorAction SilentlyContinue | Where-Object Path -eq $updateExe)
    }
    $app = Start-WithArguments $exe @('--data-root', $profile)
    if (!$SwiftWinUI) {
        Wait-For 'Cra 0.0.2 to reopen and save the working profile' {
            (Get-Item -LiteralPath $sidebarPath -ErrorAction SilentlyContinue).LastWriteTimeUtc -gt $oldSave
        }
    }
    Close-Browser $app
    if ($SwiftWinUI -and (Get-Item -LiteralPath $sidebarPath).LastWriteTimeUtc -le $oldSave) {
        throw 'The updated WinUI app did not reopen and save the migrated profile.'
    }
    Confirm-SavedSidebar $sidebarPath $spaceId $tabId
    Write-Host 'Cra 0.0.1 rejected a tampered feed, downloaded the valid update, and upgraded to 0.0.2 in place.'
    if ($SwiftWinUI) {
        $result = Join-Path $temp 'browser-smoke.json'
        $url = "$baseUrl$browserFixtureName"
        $app = Start-WithArguments $exe @('--data-root', (Join-Path $temp 'browser-profile'), '--smoke', $result, '--smoke-url', $url)
        if (!$app.WaitForExit(180000) -or !(Test-Path -LiteralPath $result -PathType Leaf)) {
            throw 'The installed WinUI browser did not return navigation smoke results.'
        }
        $evidence = Get-Content -LiteralPath $result -Raw
        Write-Host $evidence
        $browser = $evidence | ConvertFrom-Json
        if ($app.ExitCode -ne 0 -or $browser.passed -ne $true -or $browser.swift -ne $true -or
            $browser.engine -ne 'WinUI WebView2' -or $browser.url -ne $url -or $browser.title -ne 'Cra Swift Fixture' -or
            $browser.rendered -ne $true -or $browser.heading -ne 'Browser rendering fixture') {
            throw 'The installed WinUI browser did not render the fixture after upgrading.'
        }

        $result = Join-Path $temp 'model-smoke.json'
        $macFixture = Join-Path $repo 'Tests/Fixtures/LongSidebarProfile/sidebar.json'
        $app = Start-WithArguments $exe @('--model-smoke', $result, '--model-fixture', $macFixture,
            '--windows-preview-fixture', $sourceFixture)
        if (!$app.WaitForExit(30000) -or !(Test-Path -LiteralPath $result -PathType Leaf)) {
            throw 'The installed WinUI browser did not return model smoke results.'
        }
        $evidence = Get-Content -LiteralPath $result -Raw
        Write-Host $evidence
        $model = $evidence | ConvertFrom-Json
        if ($app.ExitCode -ne 0 -or $model.passed -ne $true -or $model.checks.macSidebarTreeCompatibility -ne $true -or
            $model.checks.previewWorkspaceMigrates -ne $true -or $model.checks.previewMigrationRunsOnce -ne $true) {
            throw 'The installed WinUI browser failed the shared Mac and Windows preview profile fixtures.'
        }
    } else {
        & (Join-Path $PSScriptRoot 'test-windows-browser.ps1') -AppPath $exe -RequireSharedCore:$RequireSharedCore
    }
} catch {
    $diagnostics = @($log, (Join-Path $env:LOCALAPPDATA "velopack/velopack_$id.log"))
    foreach ($file in $diagnostics | Where-Object { Test-Path -LiteralPath $_ }) {
        Write-Host (Get-Content -LiteralPath $file -Tail 30 | Out-String)
    }
    throw
} finally {
    if ($app -and !$app.HasExited) { $app.Kill(); $null = $app.WaitForExit(5000) }
    if ($server) {
        New-Item -ItemType File -Path $feedStop -Force | Out-Null
        $null = Wait-Job -Job $server -Timeout 35
        Remove-Job -Job $server -Force
    }
    if (Test-Path -LiteralPath $updateExe) {
        $process = Start-WithArguments $updateExe @('uninstall', '--silent')
        $null = $process.WaitForExit(60000)
    }
    $env:CRA_WINDOWS_UPDATE_KEY = $savedKey
    Remove-Item -LiteralPath $temp -Recurse -Force
}
