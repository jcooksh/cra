#requires -Version 7.4
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$config = Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'runtime.json') | ConvertFrom-Json
$minimum = [version] ($config.version + '.0')
$ready = Get-AppxPackage -Name 'Microsoft.WindowsAppRuntime.2' |
    Where-Object { $_.Architecture -eq 'X64' -and [version] $_.Version -ge $minimum } |
    Select-Object -First 1
if ($ready) {
    Write-Host "Windows App Runtime $($ready.Version) is already registered."
    return
}

$installer = Join-Path ([IO.Path]::GetTempPath()) "Cra-WindowsAppRuntime-$([guid]::NewGuid().ToString('N')).exe"
try {
    Invoke-WebRequest -Uri $config.installer -OutFile $installer -TimeoutSec 180
    if ((Get-Item -LiteralPath $installer).Length -ne $config.size -or
        (Get-FileHash -LiteralPath $installer -Algorithm SHA256).Hash -ne $config.sha256) {
        throw 'Windows App Runtime installer hash did not match.'
    }
    if ((Get-AuthenticodeSignature -LiteralPath $installer).Status -ne 'Valid') {
        throw 'Windows App Runtime installer signature did not validate.'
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
