[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $AppPath,
    [string] $ResultPath,
    [switch] $RequireSharedCore
)

$ErrorActionPreference = 'Stop'
$app = (Resolve-Path -LiteralPath $AppPath).Path
if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
    throw 'The browser smoke test requires a Windows desktop.'
}
$root = Join-Path ([IO.Path]::GetTempPath()) "cra-browser-test-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $root | Out-Null
$localResult = Join-Path $root 'results.json'

try {
    $process = Start-Process -FilePath $app -ArgumentList @('--data-root', "`"$root`"", '--smoke', "`"$localResult`"") -PassThru
    if (!$process.WaitForExit(240000)) {
        $process.Kill()
        throw 'Cra browser smoke test timed out.'
    }
    if (!(Test-Path -LiteralPath $localResult -PathType Leaf)) {
        throw "Cra exited with code $($process.ExitCode) without writing browser test results."
    }

    $json = Get-Content -LiteralPath $localResult -Raw
    Write-Host $json
    if ($ResultPath) { Copy-Item -LiteralPath $localResult -Destination $ResultPath -Force }
    $evidence = $json | ConvertFrom-Json
    if ($process.ExitCode -ne 0 -or !$evidence.passed) { throw 'Cra browser smoke test failed.' }
    if ($RequireSharedCore -and !$evidence.sharedCore) { throw 'The packaged CraCore helper was not exercised.' }
} finally {
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
}
