#Requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $AppDirectory,
    [Parameter(Mandatory)][string] $OutputDirectory,
    [Parameter(Mandatory)][ValidatePattern('^[0-9]+\.[0-9]+\.[0-9]+$')][string] $Version,
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9.]+$')][string] $PackageID,
    [Parameter(Mandatory)][string] $PublicKey,
    [ValidatePattern('^[A-Za-z0-9._-]+$')][string] $Channel = 'win-x64',
    [string] $ReleaseNotes,
    [string] $Icon,
    [ValidatePattern('^[0-9a-f]{40}$')][string] $SourceCommit,
    [string] $ReleaseBaseURL
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
. (Join-Path $PSScriptRoot 'ReleaseFeed.ps1')
. (Join-Path $PSScriptRoot 'UpdateConfiguration.ps1')
. (Join-Path $PSScriptRoot 'ChromiumRuntime.ps1')

$app = (Get-Item -LiteralPath $AppDirectory).FullName
foreach ($file in @('Cra.exe', 'CraHost.exe', 'CraApp.dll', 'chrome.dll', 'chrome_elf.dll', 'velopack_libc.dll')) {
    if (!(Test-Path -LiteralPath (Join-Path $app $file) -PathType Leaf)) {
        throw "The staged Windows browser is missing $file."
    }
}
$null = Get-CraChromiumAssemblyManifest (Join-Path $app 'CraHost.exe')
$destination = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
if (Test-Path -LiteralPath $destination) { throw 'Use a new output directory for each release.' }
if (!$env:CRA_WINDOWS_FEED_PRIVATE_KEY) { throw 'The release requires a signed update feed.' }
if ($SourceCommit) {
    if (!$env:CRA_WINDOWS_SIGN_PARAMS -or !$ReleaseBaseURL) {
        throw 'A paired release requires Authenticode signing and the compiled update base URL.'
    }
    $ReleaseBaseURL = Get-CraReleaseBaseURL $ReleaseBaseURL
}

$vpk = (Get-Command vpk -CommandType Application -ErrorAction Stop).Source
if ((& $vpk --help | Out-String) -notmatch 'Velopack CLI 1\.2\.161\b') {
    throw 'Use Velopack CLI 1.2.161 to match the native updater.'
}

$parent = Split-Path $destination -Parent
$null = New-Item -Type Directory -Force -Path $parent
$stage = Join-Path $parent ('.cra-release-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -Type Directory -Path $stage
try {
    $arguments = @('--legacyConsole', '--skip-updates', 'pack', '--packId', $PackageID, '--packTitle', 'Cra', '--packVersion', $Version,
        '--packDir', $app, '--mainExe', 'Cra.exe', '--runtime', 'win-x64', '--channel', $Channel,
        '--noPortable', '--delta', 'None', '--outputDir', $stage)
    if ($ReleaseNotes) { $arguments += @('--releaseNotes', (Get-Item -LiteralPath $ReleaseNotes).FullName) }
    if ($Icon) { $arguments += @('--icon', (Get-Item -LiteralPath $Icon).FullName) }
    if ($env:CRA_WINDOWS_SIGN_PARAMS) { $arguments += @('--signParams', $env:CRA_WINDOWS_SIGN_PARAMS) }

    # Velopack does not need the release-feed key in its process environment.
    $feedKey = $env:CRA_WINDOWS_FEED_PRIVATE_KEY
    try {
        $env:CRA_WINDOWS_FEED_PRIVATE_KEY = $null
        & $vpk @arguments | Out-Host
    } finally {
        $env:CRA_WINDOWS_FEED_PRIVATE_KEY = $feedKey
    }

    $installers = @(Get-ChildItem -LiteralPath $stage -File -Filter '*-Setup.exe')
    if ($installers.Count -ne 1) { throw 'Velopack must produce one Windows installer.' }
    if ($env:CRA_WINDOWS_SIGN_PARAMS -and (Get-AuthenticodeSignature -LiteralPath $installers[0].FullName).Status -ne 'Valid') {
        throw 'Windows could not verify the Authenticode signature on the installer.'
    }
    $installer = $installers[0]
    $paired = @{}
    if ($SourceCommit) {
        $stableName = 'Cra-Windows-x64-Setup.exe'
        if ($installer.Name -cne $stableName) {
            Rename-Item -LiteralPath $installer.FullName -NewName $stableName
            $installer = Get-Item -LiteralPath (Join-Path $stage $stableName)
        }
        $paired.Release = @{
            commit = $SourceCommit
            version = $Version
            updateBaseURL = $ReleaseBaseURL
            installer = @{
                name = $installer.Name
                size = $installer.Length
                sha256 = (Get-FileHash -LiteralPath $installer.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
            }
        }
    }
    $package = Write-CraSignedReleaseFeed -Directory $stage -PackageID $PackageID -Version $Version -Channel $Channel -PublicKey $PublicKey @paired
    $files = @($installer.FullName, $package, (Join-Path $stage "Cra-updates-$Channel.json"))
    $checksums = foreach ($file in $files) {
        $hash = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash.ToLowerInvariant()
        "$hash  $([IO.Path]::GetFileName($file))"
    }
    $checksums | Set-Content -LiteralPath (Join-Path $stage 'SHA256SUMS-Windows.txt') -Encoding utf8NoBOM
    [IO.Directory]::Move($stage, $destination)
} finally {
    if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
}
