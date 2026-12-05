#Requires -Version 7.4
[CmdletBinding()]
param([Parameter(Mandatory)][string] $RunRoot,[Parameter(Mandatory)][string] $ReceiptDirectory)
$ErrorActionPreference='Stop'; $PSNativeCommandUseErrorActionPreference=$true; $ProgressPreference='SilentlyContinue'
$root=(Get-Item -LiteralPath $RunRoot).FullName
$receipt=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ReceiptDirectory)
if ($receipt.Equals($root,[StringComparison]::OrdinalIgnoreCase) -or
    $receipt.StartsWith($root + [IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)) {
    throw 'The evidence directory must be separate from disposable test data.'
}
$port=[int](Get-Content -LiteralPath (Join-Path $root 'port.txt') -Raw)
$title='CraSignedUpgradeProof-'+[guid]::NewGuid().ToString('N')
$pwsh=(Get-Process -Id $PID).Path
$hostLog=Join-Path $env:TEMP "$title.log"
$script=Join-Path $env:TEMP "$title.ps1"
@'
param([string] $RunRoot,[string] $ReceiptDirectory,[int] $TlsPort,[string] $HostLog)
try {
    & (Join-Path $RunRoot 'setup/account-host.ps1') -RunRoot $RunRoot -ReceiptDirectory $ReceiptDirectory -TlsPort $TlsPort *>&1 | Out-File -LiteralPath $HostLog
    exit 0
} catch {
    $_ | Out-File -LiteralPath $HostLog -Append
    exit 1
}
'@ | Set-Content -LiteralPath $script
$identity=[Security.Principal.WindowsIdentity]::GetCurrent().Name
$principal=New-ScheduledTaskPrincipal -UserId $identity -LogonType Interactive -RunLevel Highest
$args='-NoProfile -NonInteractive -WindowStyle Hidden -File "{0}" -RunRoot "{1}" -ReceiptDirectory "{2}" -TlsPort {3} -HostLog "{4}"' -f $script,$root,$receipt,$port,$hostLog
$action=New-ScheduledTaskAction -Execute $pwsh -Argument $args
$settings=New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 12) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
try {
    Register-ScheduledTask -TaskName $title -Action $action -Principal $principal -Settings $settings | Out-Null
    Start-ScheduledTask -TaskName $title
    $end=(Get-Date).AddMinutes(12)
    do {
        Start-Sleep -Milliseconds 500
        $task=Get-ScheduledTask -TaskName $title
        $state=Get-ScheduledTaskInfo -TaskName $title
        if ($state.LastRunTime.Year -gt 2000 -and $task.State -ne 'Running' -and $state.LastTaskResult -ne 267009) { break }
    } while ((Get-Date) -lt $end)
    if (Test-Path -LiteralPath $hostLog) { Get-Content -LiteralPath $hostLog }
    if (Test-Path -LiteralPath (Join-Path $receipt 'cleanup.log')) { Get-Content -LiteralPath (Join-Path $receipt 'cleanup.log') }
    if ($state.LastTaskResult -ne 0 -or !(Test-Path -LiteralPath (Join-Path $receipt 'success'))) { throw "The signed Windows upgrade did not pass. Evidence is in $receipt." }
    Write-Host "Full signed Windows upgrade evidence: $receipt"
} finally {
    if ((Get-ScheduledTask -TaskName $title -ErrorAction SilentlyContinue).State -ne 'Running') {
        Unregister-ScheduledTask -TaskName $title -Confirm:$false -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $script,$hostLog -Force -ErrorAction SilentlyContinue
        if (Get-ScheduledTask -TaskName $title -ErrorAction SilentlyContinue) { throw 'The disposable host task remained registered.' }
        if (Test-Path -LiteralPath (Join-Path $receipt 'cleanup.log')) { Add-Content (Join-Path $receipt 'cleanup.log') 'PASS The disposable desktop task registration and wrapper scripts were removed.' }
    }
}
