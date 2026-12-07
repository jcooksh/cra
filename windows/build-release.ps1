#Requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $CheckoutRoot,
    [Parameter(Mandatory)][string] $OutputDirectory,
    [Parameter(Mandatory)][ValidatePattern('^[0-9]+\.[0-9]+\.[0-9]+$')][string] $Version,
    [Parameter(Mandatory)][string] $ReleaseBaseURL,
    [Parameter(Mandatory)][ValidatePattern('^[A-Za-z0-9.]+$')][string] $PackageID,
    [Parameter(Mandatory)][string] $PublicKey,
    [ValidatePattern('^[A-Za-z0-9._-]+$')][string] $Channel = 'win-x64',
    [ValidateRange(1, 128)][int] $EngineJobs = 6,
    [string] $VelopackArchive,
    [string] $ReleaseNotes,
    [string] $Icon,
    [switch] $PairedRelease
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
if (!$env:CRA_WINDOWS_FEED_PRIVATE_KEY) { throw 'The release requires a signed update feed.' }

$commit = ''
if ($PairedRelease) {
    if (!$env:CRA_WINDOWS_SIGN_PARAMS) { throw 'A paired release requires Authenticode signing.' }
    $repo = Split-Path $PSScriptRoot -Parent
    $python = (Get-Command python.exe -CommandType Application | Select-Object -First 1).Source
    $pairedTool = Join-Path $repo 'scripts/paired-release.py'
    $commit = (& $python $pairedTool source --checkout $repo).Trim()
}

$output = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
if (Test-Path -LiteralPath $output) { throw 'Use a new output directory for each release.' }

$parent = Split-Path $output -Parent
$null = New-Item -ItemType Directory -Path $parent -Force
$work = Join-Path $parent ('.cra-build-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $work
try {
    $launcher = Join-Path $work 'launcher'
    $app = Join-Path $work 'application'
    $stage = Join-Path $work 'stage'

    # Build with public update settings. Keep the signing key out of compiler,
    # dependency build and launcher processes.
    $feedKey = $env:CRA_WINDOWS_FEED_PRIVATE_KEY
    $signParams = $env:CRA_WINDOWS_SIGN_PARAMS
    try {
        $env:CRA_WINDOWS_FEED_PRIVATE_KEY = $null
        $env:CRA_WINDOWS_SIGN_PARAMS = $null
        & "$PSScriptRoot/build.ps1" -BuildApplication -OutputDirectory $app -ReleaseBaseURL $ReleaseBaseURL `
            -ReleasePackageID $PackageID -ReleasePublicKey $PublicKey -ReleaseChannel $Channel -VelopackArchive $VelopackArchive
        & "$PSScriptRoot/build-launcher.ps1" -OutputDirectory $launcher -VelopackArchive $VelopackArchive
        $engine = & "$PSScriptRoot/build-chromium.ps1" -CheckoutRoot $CheckoutRoot -Jobs $EngineJobs
        & "$PSScriptRoot/stage-application.ps1" -EngineDirectory $engine.EngineDirectory -LauncherDirectory (Join-Path $launcher 'app') `
            -ApplicationDirectory (Join-Path $app 'app') -OutputDirectory $stage -Version $Version
    } finally {
        $env:CRA_WINDOWS_FEED_PRIVATE_KEY = $feedKey
        $env:CRA_WINDOWS_SIGN_PARAMS = $signParams
    }

    & python.exe (Join-Path $PSScriptRoot 'verify-upstream-sources.py')
    $paired = @{}
    if ($PairedRelease) {
        if ((& $python $pairedTool source --checkout $repo).Trim() -cne $commit) {
            throw 'The paired release checkout changed during the build.'
        }
        $paired.SourceCommit = $commit
        $paired.ReleaseBaseURL = $ReleaseBaseURL
    }
    & "$PSScriptRoot/package-release.ps1" -AppDirectory $stage -OutputDirectory $output -Version $Version `
        -PackageID $PackageID -PublicKey $PublicKey -Channel $Channel -ReleaseNotes $ReleaseNotes -Icon $Icon @paired
} finally {
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
}
