# Called inside a console owned by the signed-in user.
param([string]$Executable, [string]$Receipt, [switch]$SwiftTesting)
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class CraVisibleConsole {
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window, int command);
    [DllImport("user32.dll")] public static extern bool IsZoomed(IntPtr window);
    [DllImport("user32.dll")] public static extern IntPtr MonitorFromWindow(IntPtr window, uint flags);
    [DllImport("user32.dll")] public static extern IntPtr MonitorFromPoint(long origin, uint flags);
}
'@
$Host.UI.RawUI.WindowTitle = "Cra Windows | $([IO.Path]::GetFileNameWithoutExtension($Executable))"
$window = [CraVisibleConsole]::GetConsoleWindow()
if ($window -eq [IntPtr]::Zero) { throw 'No native test console is available.' }
$null = [CraVisibleConsole]::ShowWindow($window, 3)
$deadline = (Get-Date).AddSeconds(12)
do {
    $null = [CraVisibleConsole]::SetForegroundWindow($window)
    $foreground = [CraVisibleConsole]::GetForegroundWindow() -eq $window -and [CraVisibleConsole]::IsZoomed($window)
    if ($foreground) { break }
    Start-Sleep -Milliseconds 150
} while ((Get-Date) -lt $deadline)
if (!$foreground -or [CraVisibleConsole]::MonitorFromWindow($window, 2) -ne [CraVisibleConsole]::MonitorFromPoint(0, 1)) {
    throw 'Cannot verify a maximized foreground test on the primary monitor.'
}
$confirmation = 'PASS maximized console is foreground on the primary Windows desktop'
Write-Host $confirmation
if ($SwiftTesting) {
    $xunit = "$Receipt.xml"
    & $Executable --xunit-output $xunit
    $status = $LASTEXITCODE
    if (!(Test-Path -LiteralPath $xunit)) { throw 'Swift Testing did not write its xUnit report.' }
    [xml]$report = Get-Content -LiteralPath $xunit -Raw
    $total = $report.SelectNodes('//testcase').Count
    $failed = $report.SelectNodes('//testcase[failure or error]').Count
    $skipped = $report.SelectNodes('//testcase[skipped]').Count
    @($confirmation, "Swift Testing reported $total test cases, $failed failed, $skipped skipped.") |
        Tee-Object -FilePath $Receipt
    if ($status -ne 0 -or $total -eq 0 -or $failed -ne 0) { exit 1 }
    'PASS framework integration finished' | Tee-Object -FilePath $Receipt -Append
} elseif ([IO.Path]::GetFileName($Executable) -eq 'CraPageWatchServiceTests.exe') {
    $lines = @(& $Executable)
    $status = $LASTEXITCODE
    @($confirmation) + $lines | Tee-Object -FilePath $Receipt
    if ($status -ne 0 -or !($lines -match '^Page watch: [1-9][0-9]* checks passed$')) { exit 1 }
    'PASS framework integration finished' | Tee-Object -FilePath $Receipt -Append
} else {
    & $Executable --self-test --result $Receipt
    $status = $LASTEXITCODE
    if ($status -ne 0) { exit $status }
    if (!(Test-Path -LiteralPath $Receipt)) { throw 'The test did not write a receipt.' }
    Add-Content -LiteralPath $Receipt -Value $confirmation
}
Start-Sleep -Seconds 3
exit 0
