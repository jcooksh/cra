# A Windows SSH session has no interactive desktop. Launch the test as the same
# signed-in user and let the test verify its own HWND on the primary monitor.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$Executable,
    [Parameter(Mandatory)][string]$ResultDirectory,
    [switch]$OnDesktop,
    [string]$Receipt
)
$ErrorActionPreference = 'Stop'
$exe = (Get-Item -LiteralPath $Executable).FullName
$result = [IO.Directory]::CreateDirectory($ResultDirectory).FullName
if ($OnDesktop) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class CraTestForeground {
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string name, string title);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr window, int command);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint from, uint to, bool attach);
    public static bool Activate(uint child, string windowClass) {
        IntPtr w = IntPtr.Zero;
        uint pid;
        while ((w = FindWindowEx(IntPtr.Zero, w, windowClass, null)) != IntPtr.Zero) {
            GetWindowThreadProcessId(w, out pid);
            if (pid != child || !IsWindowVisible(w)) continue;
            var front = GetForegroundWindow();
            if (front == w) return true;
            uint foreground = GetWindowThreadProcessId(front, out pid), current = GetCurrentThreadId();
            bool attached = foreground != 0 && foreground != current && AttachThreadInput(current, foreground, true);
            try {
                ShowWindowAsync(w, 3); // SW_MAXIMIZE
                SetForegroundWindow(w);
                return GetForegroundWindow() == w;
            } finally { if (attached) AttachThreadInput(current, foreground, false); }
        }
        return false;
    }
}
'@
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = $exe
    $start.Arguments = '--self-test --result "{0}"' -f $Receipt
    $start.WorkingDirectory = Split-Path $exe
    $start.UseShellExecute = $false
    # The test creates its own window. Suppress the competing console HWND.
    $start.CreateNoWindow = $true
    $class = if ([IO.Path]::GetFileName($exe) -eq "CraCefLinkSummaryTests.exe") { "CraCefLinkSummaryTests" } else { "CraFrameworkWindow" }
    $child = [Diagnostics.Process]::Start($start)
    try {
        $timeout = (Get-Date).AddSeconds(12)
        while (!$child.HasExited -and (Get-Date) -lt $timeout) {
            if ([CraTestForeground]::Activate([uint32]$child.Id, $class)) { break }
            Start-Sleep -Milliseconds 150
        }
        if (!$child.WaitForExit(90000)) {
            $child.Kill()
            throw "Foreground test timed out."
        }
        exit $child.ExitCode
    } finally { $child.Dispose() }
}
$testId = [Guid]::NewGuid().ToString('N')
$name = "Cra-Framework-Test-$testId"
$log = Join-Path $result "$testId.txt"
$user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
$shell = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
$arguments = '-NoProfile -NonInteractive -WindowStyle Hidden -File "{0}" -OnDesktop -Executable "{1}" -ResultDirectory "{2}" -Receipt "{3}"' -f $PSCommandPath, $exe, $result, $log
$action = New-ScheduledTaskAction -Execute $shell -Argument $arguments -WorkingDirectory (Split-Path $exe)
$settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 2) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
$registered = $false
try {
    Register-ScheduledTask -TaskName $name -Action $action -Principal $principal -Settings $settings | Out-Null
    $registered = $true
    Start-ScheduledTask -TaskName $name
    $timeout = (Get-Date).AddMinutes(2)
    do {
        Start-Sleep -Milliseconds 500
        $task = Get-ScheduledTask -TaskName $name
        $status = Get-ScheduledTaskInfo -TaskName $name
        if ($status.LastRunTime.Year -gt 2000 -and $task.State -ne 'Running' -and $status.LastTaskResult -ne 267009) { break }
    } while ((Get-Date) -lt $timeout)
    if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log }
    if ((Get-Date) -ge $timeout) { throw "Interactive Windows test timed out. See $log" }
    if ($status.LastTaskResult -ne 0) { throw ("Desktop process exited with 0x{0:X8}. See {1}" -f $status.LastTaskResult, $log) }
    if (!(Test-Path -LiteralPath $log) -or !(Select-String -LiteralPath $log -Pattern '^PASS framework integration finished$' -Quiet)) {
        throw "Desktop test did not produce a passing receipt at $log."
    }
    "Desktop test receipt: $log"
}
finally {
    if ($registered) {
        if ((Get-ScheduledTask -TaskName $name).State -eq 'Running') { Stop-ScheduledTask -TaskName $name }
        Unregister-ScheduledTask -TaskName $name -Confirm:$false
    }
}
