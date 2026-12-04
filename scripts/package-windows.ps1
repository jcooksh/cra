#requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string] $Version,
    [string] $OutputDirectory,
    [string] $CoreDirectory,
    [switch] $SkipSharedCore,
    [switch] $SwiftWinUI,
    [string] $UpdateBaseUrl = 'https://github.com/VictorKildahl/cra/releases/latest/download/',
    [ValidatePattern('^[A-Za-z0-9.]+$')]
    [string] $PackageId = 'Cra.Browser',
    [string] $PackageTitle = 'Cra',
    [string] $SigningConfiguration
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$repo = Split-Path $PSScriptRoot -Parent
$windows = Join-Path $repo 'windows'
$project = Join-Path $windows 'Cra.Windows/Cra.Windows.csproj'
$icon = Join-Path $windows 'Cra.Windows/Cra.ico'
$channel = 'win-x64'

if (!$OutputDirectory) {
    $OutputDirectory = Join-Path $repo "build/windows/$Version"
}
$OutputDirectory = [IO.Path]::GetFullPath($OutputDirectory)
$url = [uri] $UpdateBaseUrl
if (!$url.IsAbsoluteUri -or ($url.Scheme -ne 'https' -and !($url.IsLoopback -and $url.Scheme -eq 'http'))) {
    throw 'UpdateBaseUrl must point to an HTTPS release directory or a loopback HTTP test server.'
}
if ($SkipSharedCore -and ($env:GITHUB_ACTIONS -eq 'true' -or !$url.IsLoopback -or $PackageId -eq 'Cra.Browser' -or $CoreDirectory)) {
    throw 'Skipping CraCore requires a local preview, loopback update feed and separate package ID.'
}
if ($SwiftWinUI -and (!$IsWindows -or $SkipSharedCore -or $CoreDirectory)) {
    throw 'Native Swift WinUI packaging requires Windows and builds CraCore directly into the app.'
}
$UpdateBaseUrl = $UpdateBaseUrl.TrimEnd('/') + '/'

if (!$env:CRA_WINDOWS_UPDATE_KEY) {
    throw 'Set CRA_WINDOWS_UPDATE_KEY to a base64-encoded ECDSA P-256 private key in PKCS#8 DER format.'
}
$signingKey = [Security.Cryptography.ECDsa]::Create()
$privateKey = [Convert]::FromBase64String($env:CRA_WINDOWS_UPDATE_KEY)
try {
    $bytesRead = 0
    $signingKey.ImportPkcs8PrivateKey($privateKey, [ref] $bytesRead)
    if ($bytesRead -ne $privateKey.Length -or $signingKey.KeySize -ne 256) {
        throw 'CRA_WINDOWS_UPDATE_KEY must contain one ECDSA P-256 private key.'
    }
} finally {
    [Array]::Clear($privateKey)
}
$publicKey = [Convert]::ToBase64String($signingKey.ExportSubjectPublicKeyInfo())

# Publish and pack in a fresh directory so files from an older build cannot enter this installer.
$scratch = Join-Path ([IO.Path]::GetTempPath()) "cra-windows-$([guid]::NewGuid())"
$publish = Join-Path $scratch 'app'
$packages = Join-Path $scratch 'packages'
New-Item -ItemType Directory -Path $publish, $packages | Out-Null
try {
    $savedKey = $env:CRA_WINDOWS_UPDATE_KEY
    Remove-Item Env:CRA_WINDOWS_UPDATE_KEY
    try {
        if ($SwiftWinUI) {
            $nativeOptions = @{
                OutputDirectory = $publish
                UpdateBaseUrl = $UpdateBaseUrl
                UpdatePublicKey = $publicKey
                UpdatePackageId = $PackageId
            }
            & (Join-Path $windows 'Swift/WinRT/build.ps1') @nativeOptions
        } else {
            $publishOptions = @(
                'publish', $project, '--configuration', 'Release', '--runtime', 'win-x64',
                '--self-contained', '--output', $publish, '-p:EnableWindowsTargeting=true',
                "-p:Version=$Version", "-p:CraWindowsUpdatePublicKey=$publicKey",
                "-p:CraWindowsUpdateBaseUrl=$UpdateBaseUrl"
            )
            dotnet @publishOptions

            if (!$SkipSharedCore) {
                if ($CoreDirectory) {
                    Copy-Item -LiteralPath (Resolve-Path -LiteralPath $CoreDirectory) -Destination (Join-Path $publish 'Core') -Recurse
                } else {
                    & (Join-Path $PSScriptRoot 'build-windows-core.ps1') -OutputDirectory $publish
                }
                if (!(Test-Path -LiteralPath (Join-Path $publish 'Core/CraCore.exe') -PathType Leaf)) {
                    throw 'The package must contain the shared CraCore Windows helper.'
                }
            }
        }

        $packOptions = @(
            'pack', '--channel', $channel, '--runtime', 'win10-x64',
            '--packId', $PackageId, '--packTitle', $PackageTitle, '--packAuthors', 'Cra contributors',
            '--packVersion', $Version, '--packDir', $publish, '--outputDir', $packages,
            '--mainExe', 'Cra.exe', '--icon', $icon, '--framework', 'webview2,vcredist143-x64',
            '--exclude', '.*\.(pdb|exp|lib)$',
            '--delta', 'None', '--noPortable', '--shortcuts', 'StartMenuRoot'
        )
        if ($SigningConfiguration) {
            $packOptions += @('--azureTrustedSignFile', (Resolve-Path -LiteralPath $SigningConfiguration).Path)
        }
        if (!$IsWindows) {
            $packOptions = @('[win]') + $packOptions
        }
        Push-Location $windows
        try {
            dotnet tool restore
            dotnet tool run vpk -- @packOptions
        } finally {
            Pop-Location
        }
    } finally {
        $env:CRA_WINDOWS_UPDATE_KEY = $savedKey
    }

    $assetFeed = Get-Content -LiteralPath (Join-Path $packages "releases.$channel.json") -Raw | ConvertFrom-Json
    $assets = @($assetFeed.Assets)
    if ($assets.Count -ne 1 -or $assets[0].SHA256 -notmatch '^[0-9A-Fa-f]{64}$') {
        throw 'Expected exactly one Velopack package with a SHA-256 checksum.'
    }
    $asset = $assets[0]
    $updateFile = Join-Path $packages $asset.FileName
    if ((Get-FileHash -Algorithm SHA256 -LiteralPath $updateFile).Hash -ne $asset.SHA256) {
        throw 'The packaged update does not match its feed checksum.'
    }

    $payload = @{ channel = $channel; feed = $assetFeed } | ConvertTo-Json -Depth 12 -Compress
    $payloadBytes = [Text.Encoding]::UTF8.GetBytes($payload)
    $signature = $signingKey.SignData($payloadBytes, [Security.Cryptography.HashAlgorithmName]::SHA256,
        [Security.Cryptography.DSASignatureFormat]::Rfc3279DerSequence)
    $signedFeed = @{
        payload = [Convert]::ToBase64String($payloadBytes)
        signature = [Convert]::ToBase64String($signature)
    } | ConvertTo-Json -Compress

    $setups = @(Get-ChildItem -LiteralPath $packages -Filter '*-Setup.exe')
    if ($setups.Count -ne 1) {
        throw 'Expected exactly one Velopack Windows setup executable.'
    }
    if ($SigningConfiguration -and (Get-AuthenticodeSignature -LiteralPath $setups[0].FullName).Status -ne 'Valid') {
        throw 'Windows setup does not have a valid Authenticode signature.'
    }
    New-Item -ItemType Directory -Force -Path $OutputDirectory | Out-Null
    Copy-Item -LiteralPath $setups[0].FullName -Destination (Join-Path $OutputDirectory 'Cra-Windows-x64-Setup.exe')
    Copy-Item -LiteralPath $updateFile -Destination $OutputDirectory
    $signedFeed | Set-Content -LiteralPath (Join-Path $OutputDirectory "Cra-updates-$channel.json") -Encoding utf8
    Write-Host "Packaged Cra $Version for Windows in $OutputDirectory."
} finally {
    $signingKey.Dispose()
    Remove-Item -LiteralPath $scratch -Recurse -Force
}
