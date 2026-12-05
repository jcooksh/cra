#Requires -Version 7.4
[CmdletBinding()]
param([string] $RunRoot, [string] $ExpectedSID, [int] $TlsPort)
$ErrorActionPreference='Stop'; $PSNativeCommandUseErrorActionPreference=$true; $ProgressPreference='SilentlyContinue'
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
$principal=[Security.Principal.WindowsPrincipal]::new($identity)
if ($identity.User.Value -cne $ExpectedSID -or $identity.IsSystem -or $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'The signed update gate must run as the authorized standard disposable account.'
}
if ((Get-Process -Id $PID).SessionId -eq 0) { throw 'The upgrade must run on the signed-in desktop.' }
$localName=$identity.Name.Split('\')[-1]
$profile=[Environment]::ExpandEnvironmentVariables((Get-ItemPropertyValue -LiteralPath "HKLM:/SOFTWARE/Microsoft/Windows NT/CurrentVersion/ProfileList/$ExpectedSID" -Name ProfileImagePath))
if ($localName -cnotmatch '^CraUpd[a-f0-9]{12}$' -or (Split-Path $profile -Leaf) -ine $localName -or !(Test-Path -LiteralPath $profile -PathType Container)) {
    throw 'The registered profile does not belong to the disposable Windows account.'
}
$env:USERPROFILE=$profile
$env:LOCALAPPDATA=Join-Path $profile 'AppData/Local'
$env:APPDATA=Join-Path $profile 'AppData/Roaming'
$env:TEMP=Join-Path $env:LOCALAPPDATA 'Temp'
$env:TMP=$env:TEMP
$result=Join-Path $RunRoot 'result'; $receipt=Join-Path $result 'client.log'
$cert=[Security.Cryptography.X509Certificates.X509Certificate2]::new((Join-Path $RunRoot 'client/test-root.cer'))
$store=[Security.Cryptography.X509Certificates.X509Store]::new('Root','CurrentUser')
$feed="https://127.0.0.1:$TlsPort/Cra-updates-win-x64.json"
$imported=$false
try {
    $store.Open([Security.Cryptography.X509Certificates.OpenFlags]::ReadWrite)
    if ($store.Certificates.Thumbprint -contains $cert.Thumbprint) { throw 'The disposable account started with the test root trusted.' }
    try {
        $null=Invoke-WebRequest -Uri $feed -TimeoutSec 12
        throw 'The update server was trusted before importing its dedicated root.'
    } catch [System.Net.Http.HttpRequestException] {
        if ($_.Exception.InnerException -isnot [Security.Authentication.AuthenticationException]) { throw }
    }
    $store.Add($cert); $imported=$true
    if ((Invoke-WebRequest -Uri $feed -TimeoutSec 12).StatusCode -ne 200) { throw 'The normal TLS client did not verify the loopback feed.' }
    Add-Content -LiteralPath $receipt 'PASS An isolated standard user verified the HTTPS endpoint only after trusting the disposable root.'
    Write-Host 'Starting the real Velopack upgrade test on this disposable account.'
    $setup=@(Get-ChildItem -LiteralPath (Join-Path $RunRoot 'release-0.0.101') -Filter '*-Setup.exe')
    if ($setup.Count -ne 1) { throw 'Expected one real Velopack installer for the initial release.' }
    & (Join-Path $RunRoot 'client/run-installed.ps1') -Setup $setup[0].FullName -ResultDirectory $result -ExpectedAccountSID $ExpectedSID
} catch {
    Add-Content -LiteralPath $receipt "FAIL $($_.Exception.Message)"
    throw
} finally {
    if ($imported) {
        $store.Remove($cert)
        if ($store.Certificates.Thumbprint -contains $cert.Thumbprint) { throw 'The disposable certificate remained in the test account store.' }
        Add-Content -LiteralPath $receipt 'PASS The dedicated test root was removed from the disposable account.'
    }
    $store.Dispose(); $cert.Dispose()
}
