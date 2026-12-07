#Requires -Version 7.4
[CmdletBinding()]
param([string] $RunRoot, [string] $ReceiptDirectory,[int] $TlsPort)
$ErrorActionPreference='Stop'; $PSNativeCommandUseErrorActionPreference=$true; $ProgressPreference='SilentlyContinue'
$runDirectory=Get-Item -LiteralPath $RunRoot
$root=$runDirectory.FullName
if ($runDirectory.Name -cnotmatch '^CraDisposableRelease-[0-9a-f]{32}$' -or
    ($runDirectory.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
    throw 'Only a newly scoped disposable test directory may be used or removed.'
}
$evidence=(New-Item -ItemType Directory -Path $ReceiptDirectory).FullName
$receipt=Join-Path $evidence 'cleanup.log'
$result=(New-Item -ItemType Directory -Path (Join-Path $root 'result')).FullName
$cert=[Security.Cryptography.X509Certificates.X509Certificate2]::new((Join-Path $root 'client/test-root.cer'))
try {
    $thumbprint=$cert.Thumbprint
    $authority=$cert.GetNameInfo([Security.Cryptography.X509Certificates.X509NameType]::SimpleName,$false)
} finally { $cert.Dispose() }
if ($authority -cnotmatch '^Cra disposable upgrade fixture [0-9a-f]{32}$') { throw 'Only the dedicated fixture root is allowed.' }
Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public class InspectCraFixtureWindow {
    public delegate bool Visitor(IntPtr window, IntPtr value);
    [DllImport("user32.dll")] static extern bool EnumWindows(Visitor visitor, IntPtr value);
    [DllImport("user32.dll")] static extern bool EnumChildWindows(IntPtr parent, Visitor visitor, IntPtr value);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr window, StringBuilder label, int length);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr window, uint msg, IntPtr wParam, StringBuilder value, uint flags, uint timeout, out IntPtr result);
    [DllImport("user32.dll")] static extern int GetDlgCtrlID(IntPtr window);
    [DllImport("user32.dll", SetLastError=true)] static extern bool PostMessage(IntPtr window, uint msg, IntPtr wParam, IntPtr lParam);
    public static string Confirm(uint expected, string authority, string thumbprint) {
        var result = new StringBuilder();
        EnumWindows((window, _) => {
            GetWindowThreadProcessId(window, out uint pid);
            if (pid != expected || !IsWindowVisible(window)) return true;
            var label = new StringBuilder(2048);
            GetWindowText(window, label, label.Capacity);
            if (label.ToString() != "Security Warning" && label.ToString() != "Root Certificate Store") return true;
            var content = new StringBuilder();
            IntPtr yes = IntPtr.Zero;
            EnumChildWindows(window, (child, __) => {
                label.Clear();
                SendMessageTimeout(child, 0x000D, new IntPtr(label.Capacity), label, 2, 200, out IntPtr ignore);
                if (GetDlgCtrlID(child) == 6 && label.ToString() == "&Yes") yes = child;
                if (label.Length != 0) content.AppendLine(label.ToString());
                return true;
            }, IntPtr.Zero);
            var text = content.ToString();
            if (yes == IntPtr.Zero || !text.Contains(authority) || !text.Replace(" ", "").Contains(thumbprint)) return true;
            if (PostMessage(window, 0x0111, new IntPtr(6), yes)) result.AppendLine("Confirmed the authorized certificate action and CA fingerprint in the isolated account.");
            return false;
        }, IntPtr.Zero);
        return result.ToString();
    }
}
'@
function Assert-HostUnchanged {
    foreach ($scope in 'CurrentUser','LocalMachine') {
        $store=[Security.Cryptography.X509Certificates.X509Store]::new('Root',$scope)
        try {
            $store.Open([Security.Cryptography.X509Certificates.OpenFlags]::ReadOnly)
            if ($store.Certificates.Thumbprint -contains $thumbprint) { throw "The fixture CA is unexpectedly present in the host $scope store." }
        } finally { $store.Dispose() }
    }
}
Assert-HostUnchanged
$identity=[Security.Principal.WindowsIdentity]::GetCurrent()
if (!([Security.Principal.WindowsPrincipal]::new($identity)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'The approved disposable account setup requires an elevated host task.'
}
$credentialBytes=[Security.Cryptography.RandomNumberGenerator]::GetBytes(48)
try { $password=ConvertTo-SecureString ([Convert]::ToBase64String($credentialBytes)+'Aa!7') -AsPlainText -Force } finally { [Array]::Clear($credentialBytes,0,$credentialBytes.Length) }
$name='CraUpd'+[guid]::NewGuid().ToString('N').Substring(0,12)
$user=$null; $tls=$null; $dom=$null; $client=$null
try {
    $user=New-LocalUser -Name $name -Password $password -Description 'Disposable Cra installed upgrade verification' -AccountExpires (Get-Date).AddHours(2)
    $users=Get-LocalGroup -SID 'S-1-5-32-545'
    if (!((Get-LocalGroupMember -Group $users).SID.Value -contains $user.SID.Value)) { Add-LocalGroupMember -Group $users -Member $user }
    $id=$user.SID.Value
    foreach ($group in @('S-1-5-32-544','S-1-5-32-555')) {
        if ((Get-LocalGroupMember -SID $group).SID.Value -contains $id) { throw 'The new account has elevated or remote-desktop membership.' }
    }
    $remoteGroup=Get-LocalGroup -Name 'OpenSSH Users' -ErrorAction SilentlyContinue
    if ($remoteGroup -and (Get-LocalGroupMember -Group $remoteGroup).SID.Value -contains $id) { throw 'The new account can log in through OpenSSH.' }
    & icacls.exe (Join-Path $root 'client') /grant "*${id}:(OI)(CI)(RX)" | Out-Null
    & icacls.exe (Join-Path $root 'release-0.0.101') /grant "*${id}:(OI)(CI)(RX)" | Out-Null
    & icacls.exe $result /grant "*${id}:(OI)(CI)(M)" | Out-Null
    $py=(Get-Command python.exe -CommandType Application | Select-Object -First 1).Source
    $tls=Start-Process -FilePath $py -ArgumentList ('"{0}" "{1}" {2} "{3}" "{4}"' -f (Join-Path $root 'update-feed.py'),(Join-Path $root 'release-0.0.102'),$TlsPort,(Join-Path $root 'tls/server.pem'),(Join-Path $root 'tls/server-key.pem')) `
        -WindowStyle Hidden -PassThru -RedirectStandardError (Join-Path $result 'tls-server.log')
    $tlsDeadline=(Get-Date).AddSeconds(8)
    do {
        $socket=[Net.Sockets.TcpClient]::new()
        try { $socket.Connect([Net.IPAddress]::Loopback,$TlsPort); $tlsReady=$socket.Connected } catch { $tlsReady=$false } finally { $socket.Dispose() }
        if (!$tlsReady) { Start-Sleep -Milliseconds 125 }
    } while (!$tlsReady -and !$tls.HasExited -and (Get-Date) -lt $tlsDeadline)
    if (!$tlsReady -or $tls.HasExited) { throw 'The disposable HTTPS fixture did not bind to loopback.' }
    $urlFile=Join-Path $result 'fixture.url'
    $dom=Start-Process -FilePath $py -ArgumentList ('"{0}" "{1}"' -f (Join-Path $root 'fixture.py'),$urlFile) `
        -WindowStyle Hidden -PassThru -RedirectStandardError (Join-Path $result 'dom-server.log')
    $startup=(Get-Date).AddSeconds(10)
    while (!(Test-Path -LiteralPath $urlFile) -and (Get-Date) -lt $startup -and !$dom.HasExited -and !$tls.HasExited) { Start-Sleep -Milliseconds 100 }
    $base=Get-Content -LiteralPath $urlFile -Raw
    if ($base -cnotmatch '^http://127\.0\.0\.1:\d{1,5}$' -or $tls.HasExited) { throw 'Both loopback fixture services must be running.' }
    $productProof=Join-Path $root 'full-product'
    $plan=@{ versionA='0.0.101'; versionB='0.0.102'; url="$base/first"; fullProduct=(Test-Path -LiteralPath $productProof) }
    if ($plan.fullProduct) { $plan.products=Get-Content -LiteralPath $productProof -Raw | ConvertFrom-Json -AsHashtable }
    $plan | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $result 'upgrade-plan.json')
    $creds=[PSCredential]::new("$env:COMPUTERNAME\$name",$password)
    $clientPath=Join-Path $root 'client/account-client.ps1'
    $args='-NoProfile -File "{0}" -RunRoot "{1}" -ExpectedSID {2} -TlsPort {3}' -f $clientPath,$root,$id,$TlsPort
    $client=Start-Process -FilePath (Get-Process -Id $PID).Path -Credential $creds -LoadUserProfile -ArgumentList $args `
        -WorkingDirectory (Join-Path $root 'client') -WindowStyle Maximized -PassThru
    $null=$client.Handle
    $finish=(Get-Date).AddMinutes(9)
    while (!$client.WaitForExit(350) -and (Get-Date) -lt $finish) {
        $confirmation=[InspectCraFixtureWindow]::Confirm($client.Id,$authority,$thumbprint).Trim()
        if ($confirmation) { Add-Content -LiteralPath $receipt $confirmation }
    }
    if (!$client.HasExited -or $client.ExitCode -ne 0 -or !(Test-Path -LiteralPath (Join-Path $result 'success'))) {
        throw 'The disposable standard-user upgrade did not complete. Inspect the private-fixture receipts.'
    }
    foreach ($path in 'Cra-updates-win-x64\.json','[A-Za-z0-9._-]+-full\.nupkg') {
        if (!(Select-String -LiteralPath (Join-Path $result 'tls-server.log') -Pattern ('Cra Windows Updater .*GET /' + $path + ' HTTP/.* 200 ') -Quiet)) {
            throw 'The original Windows updater did not fetch both signed artifacts over TLS.'
        }
    }
    Write-Host 'The original app updater completed the disposable installed upgrade; cleaning isolated state.'
} catch {
    Add-Content -LiteralPath $receipt "FAIL $($_.Exception.Message)"
    throw
} finally {
    $cleanupErrors=[Collections.Generic.List[string]]::new()
    foreach ($process in $client,$tls,$dom) {
        if ($process) {
            try {
                if (!$process.HasExited) {
                    $process.Kill()
                    if (!$process.WaitForExit(5000)) { throw 'A disposable test process remained active.' }
                }
            } catch { $cleanupErrors.Add($_.Exception.Message) }
            finally { $process.Dispose() }
        }
    }
    if ($user) {
        # Retire only the processes and profile of this exact new account.
        $priorErrors=$cleanupErrors.Count
        $ownedAccount="$env:COMPUTERNAME\$name"
        $sid=$user.SID.Value
        try {
            $clearBy=(Get-Date).AddSeconds(30)
            do {
                Get-Process -IncludeUserName -ErrorAction SilentlyContinue |
                    Where-Object UserName -IEQ $ownedAccount | Stop-Process -Force -ErrorAction SilentlyContinue
                $profile=Get-CimInstance Win32_UserProfile -Filter "SID = '$sid'"
                if (!$profile -or !$profile.Loaded) { break }
                Start-Sleep -Milliseconds 300
            } while ((Get-Date) -lt $clearBy)
            if ($profile.Loaded) { throw 'The disposable profile is still loaded.' }
            if ($profile) {
                $profilePath=$profile.LocalPath
                Remove-CimInstance -InputObject $profile
                if (Test-Path -LiteralPath $profilePath) { throw 'The disposable profile directory remained.' }
            }
        } catch { $cleanupErrors.Add($_.Exception.Message) }
        try { Remove-LocalUser -SID $user.SID } catch { $cleanupErrors.Add($_.Exception.Message) }
        try {
            if ((Get-LocalUser -SID $user.SID -ErrorAction SilentlyContinue) -or (Get-CimInstance Win32_UserProfile -Filter "SID = '$sid'")) {
                throw 'The temporary account or its profile remained after cleanup.'
            }
        } catch { $cleanupErrors.Add($_.Exception.Message) }
        if ($cleanupErrors.Count -eq $priorErrors) {
            Add-Content -LiteralPath $receipt 'PASS The disposable standard account, exact SID profile, install, and remaining account processes were removed.'
        }
    }
    $password.Dispose()
    try {
        Assert-HostUnchanged
        Add-Content -LiteralPath $receipt 'PASS The test CA never entered the normal user or machine root stores.'
    } catch { $cleanupErrors.Add($_.Exception.Message) }
    foreach ($file in 'client.log','supervisor.log','installer.log','tls-server.log','dom-server.log','initial/component.log','replacement/component.log','initial/page.png','replacement/page.png','success') {
        $source=Join-Path $result $file
        try {
            if (Test-Path -LiteralPath $source -PathType Leaf) { Copy-Item -LiteralPath $source -Destination (Join-Path $evidence ($file.Replace('/','-'))) }
        } catch { $cleanupErrors.Add($_.Exception.Message) }
    }
    try {
        Remove-Item -LiteralPath $root -Recurse -Force
        if (Test-Path -LiteralPath $root) { throw 'The disposable test artifacts remained after cleanup.' }
        Add-Content -LiteralPath $receipt 'PASS Test-only server processes, keys and writable run artifacts were removed.'
    } catch { $cleanupErrors.Add($_.Exception.Message) }
    if ($cleanupErrors.Count) {
        foreach ($problem in $cleanupErrors) { Add-Content -LiteralPath $receipt "FAIL Cleanup: $problem" }
        throw 'Some disposable upgrade resources could not be verified as removed.'
    }
}
