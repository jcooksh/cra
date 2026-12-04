#requires -Version 7.4
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$config = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'projections.json') | ConvertFrom-Json
$minimum = [version] ($config.windowsAppSdk + '.0')
$ready = Get-AppxPackage -Name 'Microsoft.WindowsAppRuntime.2' |
    Where-Object { $_.Architecture -eq 'X64' -and [version] $_.Version -ge $minimum } |
    Select-Object -First 1
if ($ready) {
    Write-Host "Windows App Runtime $($ready.Version) is already registered."
    return
}

if ($config.windowsAppSdk -ne '2.7.0') {
    throw 'Update the pinned Windows App Runtime installer when changing the WinAppSDK version.'
}
$url = 'https://aka.ms/windowsappsdk/2.7/2.7.0/windowsappruntimeinstall-x64.exe'
$expectedHash = 'ed1ac8aa9497473389a288017c7fc352c382ba8df6c08f36ddb5815bff283b2a'
$installer = Join-Path ([IO.Path]::GetTempPath()) "Cra-WindowsAppRuntime-$([guid]::NewGuid().ToString('N')).exe"
try {
    Invoke-WebRequest -Uri $url -OutFile $installer -TimeoutSec 180
    if ((Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash -ne $expectedHash) {
        throw 'Windows App Runtime installer hash did not match.'
    }
    $process = Start-Process -FilePath $installer -ArgumentList '--quiet' -PassThru
    if (!$process.WaitForExit(180000)) {
        $process.Kill()
        throw 'Windows App Runtime installation timed out.'
    }
    if ($process.ExitCode -ne 0) {
        throw ('Windows App Runtime installation exited with 0x{0:X8}.' -f $process.ExitCode)
    }
} finally {
    if (Test-Path -LiteralPath $installer) { Remove-Item -LiteralPath $installer -Force }
}
