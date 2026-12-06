#Requires -Version 7.4
<#
.SYNOPSIS
Runs the staged component on the signed-in Windows desktop using its production
Cra.exe and a fresh isolated profile. Requires Python 3 and the Chromium version
of the staged engine. The result directory contains the screenshot and receipts.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $ApplicationDirectory,
    [Parameter(Mandatory)][string] $ResultDirectory,
    [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+\.\d+$')][string] $EngineVersion,
    [switch] $Privacy,
    [switch] $SecureDNS,
    [switch] $Find,
    [switch] $Relaunch,
    [switch] $ProfileLoads,
    [switch] $PluginFetch,
    [switch] $Fullscreen,
    [switch] $NestedWindowFullscreen,
    [switch] $LinkMenu,
    [switch] $TabMenu,
    [switch] $History,
    [switch] $WebsiteRules,
    [switch] $InstalledWebApps,
    [switch] $Appearance,
    [switch] $PageBackground,
    [switch] $BlockedPopups,
    [switch] $VideoPictureInPicture,
    [switch] $ExtensionSettings,
    [switch] $Editing,
    [switch] $Commands,
    [switch] $PageScript,
    [switch] $Zoom,
    [switch] $Print,
    [switch] $DevTools,
    [switch] $BrowserDiagnostics,
    [switch] $WindowlessPageWatch,
    [switch] $MediaSession,
    [switch] $IncognitoSession,
    [switch] $Translation,
    [switch] $Adoption,
    [switch] $OnDesktop
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$app = (Get-Item -LiteralPath $ApplicationDirectory).FullName
$result = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ResultDirectory)
$launcherPath = (Get-Item -LiteralPath (Join-Path $app 'Cra.exe')).FullName
$hostPath = (Get-Item -LiteralPath (Join-Path $app 'CraHost.exe')).FullName
foreach ($name in 'CraApp.dll', 'chrome.dll', 'chrome_elf.dll') {
    if (!(Test-Path -LiteralPath (Join-Path $app $name) -PathType Leaf)) { throw "The staged component is missing $name." }
}

if (!$OnDesktop) {
    if (Test-Path -LiteralPath $result) { throw 'Choose an unused desktop result directory.' }
    $null = New-Item -ItemType Directory -Path $result
    $taskName = 'Cra-Hosted-Chromium-Component-' + [guid]::NewGuid().ToString('N')
    $user = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Limited
    $pwsh = (Get-Process -Id $PID).Path
    $args = '-NoProfile -NonInteractive -WindowStyle Hidden -File "{0}" -OnDesktop -ApplicationDirectory "{1}" -ResultDirectory "{2}" -EngineVersion {3}' `
        -f $PSCommandPath, $app, $result, $EngineVersion
    if ($Privacy) { $args += ' -Privacy -ProfileLoads' }
    if ($Find) { $args += ' -Find' }
    if ($Relaunch) { $args += ' -Relaunch' }
    if ($PluginFetch) { $args += ' -PluginFetch' }
    if ($SecureDNS) { $args += ' -SecureDNS' }
    if ($Fullscreen) { $args += ' -Fullscreen' }
    if ($NestedWindowFullscreen) { $args += ' -NestedWindowFullscreen' }
    if ($LinkMenu) { $args += ' -LinkMenu' }
    if ($Appearance) { $args += ' -Appearance' }
    if ($PageBackground) { $args += ' -PageBackground' }
    if ($BlockedPopups) { $args += ' -BlockedPopups' }
    if ($VideoPictureInPicture) { $args += ' -VideoPictureInPicture' }
    if ($ExtensionSettings) { $args += ' -ExtensionSettings' }
    if ($Editing) { $args += ' -Editing' }
    if ($Commands) { $args += ' -Commands' }
    if ($PageScript) { $args += ' -PageScript' }
    if ($Zoom) { $args += ' -Zoom' }
    if ($Print) { $args += ' -Print' }
    if ($DevTools) { $args += ' -DevTools' }
    if ($BrowserDiagnostics) { $args += ' -BrowserDiagnostics' }
    if ($WindowlessPageWatch) { $args += ' -WindowlessPageWatch' }
    if ($MediaSession) { $args += ' -MediaSession' }
    if ($IncognitoSession) { $args += ' -IncognitoSession' }
    if ($TabMenu) { $args += ' -TabMenu' }
    if ($History) { $args += ' -History' }
    if ($WebsiteRules) { $args += ' -WebsiteRules' }
    if ($InstalledWebApps) { $args += ' -InstalledWebApps' }
    if ($Translation) { $args += ' -Translation' }
    if ($Adoption) { $args += ' -Adoption' }
    if ($ProfileLoads -and !$Privacy) { $args += ' -ProfileLoads' }
    $action = New-ScheduledTaskAction -Execute $pwsh -Argument $args -WorkingDirectory $app
    $settings = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 2) -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    try {
        Register-ScheduledTask -TaskName $taskName -Action $action -Principal $principal -Settings $settings | Out-Null
        Start-ScheduledTask -TaskName $taskName
        $deadline = (Get-Date).AddSeconds(110)
        do {
            Start-Sleep -Milliseconds 500
            $task = Get-ScheduledTask -TaskName $taskName
            $state = Get-ScheduledTaskInfo -TaskName $taskName
            if ($state.LastRunTime.Year -gt 2000 -and $task.State -ne 'Running' -and $state.LastTaskResult -ne 267009) { break }
        } while ((Get-Date) -lt $deadline)
        foreach ($name in 'component.log', 'supervisor.log', 'menu-automation.log') {
            $diagnostics = Join-Path $result $name
            if (Test-Path -LiteralPath $diagnostics) { Get-Content -LiteralPath $diagnostics }
        }
        if ($state.LastTaskResult -ne 0 -or !(Test-Path -LiteralPath (Join-Path $result 'success'))) {
            throw "Hosted Chromium component did not pass. Evidence is in $result."
        }
        Write-Host "Desktop evidence: $result"
    } finally {
        if (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue) {
            if ((Get-ScheduledTask -TaskName $taskName).State -eq 'Running') { Stop-ScheduledTask -TaskName $taskName }
            Unregister-ScheduledTask -TaskName $taskName -Confirm:$false
        }
    }
    return
}

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class CraRendererSandbox {
    [DllImport("kernel32.dll", SetLastError=true)] static extern IntPtr OpenProcess(uint access, bool inherit, uint process);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
    [DllImport("advapi32.dll", SetLastError=true)] static extern bool OpenProcessToken(IntPtr process, uint access, out IntPtr token);
    [DllImport("advapi32.dll", SetLastError=true)] static extern bool GetTokenInformation(IntPtr token, int information, IntPtr data, uint bytes, out uint length);
    [DllImport("advapi32.dll")] static extern bool IsTokenRestricted(IntPtr token);
    [DllImport("advapi32.dll")] static extern IntPtr GetSidSubAuthorityCount(IntPtr sid);
    [DllImport("advapi32.dll")] static extern IntPtr GetSidSubAuthority(IntPtr sid, uint index);

    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent, IntPtr after, string name, string title);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out uint pid);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr window, int command);
    [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr window);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] static extern bool IsZoomed(IntPtr window);
    [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr window, uint flags);
    [DllImport("user32.dll")] static extern IntPtr MonitorFromPoint(long origin, uint flags);
    [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr window, uint command);
    [DllImport("user32.dll")] static extern IntPtr GetDlgItem(IntPtr window, int id);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr window, uint message, IntPtr wParam, IntPtr lParam);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr window, StringBuilder text, int size);
    [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint from, uint to, bool attach);

    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr window, uint message, IntPtr wParam, StringBuilder text, uint flags, uint timeout, out IntPtr result);

    public static string LaunchError(uint id) {
        IntPtr window = IntPtr.Zero;
        uint pid;
        while ((window = FindWindowEx(IntPtr.Zero, window, "#32770", "Cra could not start")) != IntPtr.Zero) {
            GetWindowThreadProcessId(window, out pid);
            if (pid != id) continue;
            IntPtr child = IntPtr.Zero;
            while ((child = FindWindowEx(window, child, "Static", null)) != IntPtr.Zero) {
                var caption = new StringBuilder(1024);
                if (SendMessageTimeout(child, 0x000D, new IntPtr(caption.Capacity), caption, 2, 200, out _) != IntPtr.Zero && caption.Length > 0)
                    return caption.ToString();
            }
            return "Cra showed a startup error dialog.";
        }
        return null;
    }

    public static IntPtr CancelOwnedPrintDialog(uint browser, uint[] printProcesses, string ownerTitle) {
        var owner = FindWindowEx(IntPtr.Zero, IntPtr.Zero, "CraFrameworkWindow", ownerTitle);
        GetWindowThreadProcessId(owner, out uint ownerPid);
        if (owner == IntPtr.Zero || ownerPid != browser || !IsWindowVisible(owner)) return IntPtr.Zero;
        var dialog = IntPtr.Zero;
        while ((dialog = FindWindowEx(IntPtr.Zero, dialog, "#32770", "Print")) != IntPtr.Zero) {
            GetWindowThreadProcessId(dialog, out uint pid);
            if (Array.IndexOf(printProcesses, pid) < 0 || !IsWindowVisible(dialog) ||
                GetWindow(dialog, 4) != owner) continue; // GW_OWNER
            var cancel = GetDlgItem(dialog, 2); // IDCANCEL
            return cancel != IntPtr.Zero && IsWindowVisible(cancel) &&
                PostMessage(cancel, 0x00F5, IntPtr.Zero, IntPtr.Zero) ? dialog : new IntPtr(-1); // BM_CLICK
        }
        return IntPtr.Zero;
    }

    public static string VerifyBrowserCommand(uint id, string command) {
        var window = IntPtr.Zero;
        while ((window = FindWindowEx(IntPtr.Zero, window, "Chrome_WidgetWin_1", null)) != IntPtr.Zero) {
            GetWindowThreadProcessId(window, out uint pid);
            if (pid != id || !IsWindowVisible(window)) continue;
            var caption = new StringBuilder(256);
            GetWindowText(window, caption, caption.Capacity);
            string title = caption.ToString();
            if (command == "task-manager") {
                if (title != "Task Manager" && title != "Task Manager - Chromium") continue;
            } else if (command == "cast") {
                if (title != "Cast" && title != "Cast tab") continue;
                var owner = GetWindow(window, 4); // GW_OWNER
                var fixture = FindWindowEx(IntPtr.Zero, IntPtr.Zero, "CraFrameworkWindow", "Cra hosted Chromium component verification");
                if (owner == IntPtr.Zero || owner != fixture) continue;
            } else {
                return null;
            }
            if (PostMessage(window, 0x0010, IntPtr.Zero, IntPtr.Zero)) return title; // WM_CLOSE
        }
        return null;
    }

    public static bool Focus(uint id) {
        IntPtr window = IntPtr.Zero;
        uint pid;
        while ((window = FindWindowEx(IntPtr.Zero, window, "CraFrameworkWindow", "Cra hosted Chromium component verification")) != IntPtr.Zero) {
            GetWindowThreadProcessId(window, out pid);
            if (pid != id || !IsWindowVisible(window)) continue;
            IntPtr foreground = GetForegroundWindow();
            bool onPrimary = MonitorFromWindow(window, 2) == MonitorFromPoint(0, 1);
            if (window == foreground && IsZoomed(window) && onPrimary) return true;
            uint thread = GetWindowThreadProcessId(foreground, out pid), current = GetCurrentThreadId();
            bool attached = thread != 0 && thread != current && AttachThreadInput(current, thread, true);
            try {
                ShowWindowAsync(window, 3);
                SetForegroundWindow(window);
                return GetForegroundWindow() == window && IsZoomed(window) &&
                    MonitorFromWindow(window, 2) == MonitorFromPoint(0, 1);
            } finally { if (attached) AttachThreadInput(current, thread, false); }
        }
        return false;
    }

    public static string Read(uint id) {
        IntPtr process = OpenProcess(0x1000, false, id);
        if (process == IntPtr.Zero) return null;
        try {
            IntPtr token;
            if (!OpenProcessToken(process, 8, out token)) return null;
            try {
                uint length;
                GetTokenInformation(token, 25, IntPtr.Zero, 0, out length);
                if (length == 0 || length > 65536) return null;
                IntPtr data = Marshal.AllocHGlobal((int)length);
                try {
                    if (!GetTokenInformation(token, 25, data, length, out length)) return null;
                    IntPtr sid = Marshal.ReadIntPtr(data);
                    byte count = Marshal.ReadByte(GetSidSubAuthorityCount(sid));
                    if (count == 0) return null;
                    int integrity = Marshal.ReadInt32(GetSidSubAuthority(sid, (uint)count - 1));
                    bool restricted = IsTokenRestricted(token);
                    bool appContainer = GetTokenInformation(token, 29, data, 4, out length) && Marshal.ReadInt32(data) != 0;
                    return integrity <= 0x1000 && (restricted || appContainer)
                        ? "integrity=0x" + integrity.ToString("x") + ", restricted=" + restricted + ", AppContainer=" + appContainer
                        : null;
                } finally { Marshal.FreeHGlobal(data); }
            } finally { CloseHandle(token); }
        } finally { CloseHandle(process); }
    }
}
'@

$fixture = $null
$launcher = $null
$browser = $null
$tls = $null
try {
    $python = (Get-Command python.exe -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
    $fixtureURL = Join-Path $result 'fixture.url'
    $fixtureArgs = '"{0}" "{1}"' -f (Join-Path $PSScriptRoot 'fixture.py'), $fixtureURL
    if ($PluginFetch) {
        $tls = Join-Path $result 'untrusted-tls'
        & (Join-Path $PSScriptRoot '../InstalledUpgrade/new-tls-fixture.ps1') -OutputDirectory $tls
        $tlsURLFile = Join-Path $result 'fixture-https.url'
        $fixtureArgs += ' "{0}" "{1}" "{2}"' -f $tlsURLFile, (Join-Path $tls 'server.pem'), (Join-Path $tls 'server-key.pem')
    }
    $fixture = Start-Process -FilePath $python -ArgumentList $fixtureArgs `
        -WindowStyle Hidden -PassThru -RedirectStandardError (Join-Path $result 'fixture.log')
    $startup = (Get-Date).AddSeconds(8)
    while (!(Test-Path -LiteralPath $fixtureURL) -and (Get-Date) -lt $startup -and !$fixture.HasExited) { Start-Sleep -Milliseconds 100 }
    $base = Get-Content -LiteralPath $fixtureURL -Raw
    if ($base -cnotmatch '^http://127\.0\.0\.1:\d{1,5}$') { throw 'A loopback-only fixture URL was required.' }
    if ($PluginFetch) {
        $tlsURL = Get-Content -LiteralPath $tlsURLFile -Raw
        if ($tlsURL -cnotmatch '^https://127\.0\.0\.1:\d{1,5}$') { throw 'A loopback-only untrusted TLS fixture was required.' }
        $env:CRA_HOSTED_PLUGIN_TLS_URL = $tlsURL
    }
    $profile = Join-Path $result 'profile'
    if (Test-Path -LiteralPath $profile) { throw 'The component requires a fresh isolated profile.' }
    if ($ProfileLoads -or $Privacy -or $PluginFetch -or $Appearance -or $Translation -or $History -or $WebsiteRules -or $InstalledWebApps -or $Adoption -or $ExtensionSettings) {
        $cache = Join-Path $profile 'Chromium'
        $named = Join-Path $cache 'Profile 1'
        $null = New-Item -ItemType Directory -Path $named -Force
        $entry = @{ name = 'Cra profile fixture'; avatar_icon = 'chrome://theme/IDR_PROFILE_AVATAR_0' }
        @{profile = @{ last_used = 'Default'; info_cache = @{ 'Profile 1' = $entry } }} |
            ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $cache 'Local State') -Encoding utf8NoBOM
        $preferences = @{}
        if ($WebsiteRules) {
            $preferences.custom_handlers = @{
                registered_protocol_handlers = @(@{ protocol = 'web+cra'; url = 'https://allowed.example.invalid/handle?url=%s' })
                ignored_protocol_handlers = @(@{ protocol = 'web+cra'; url = 'https://ignored.example.invalid/handle?url=%s' })
            }
        }
        ConvertTo-Json -InputObject $preferences -Depth 5 | Set-Content -LiteralPath (Join-Path $named 'Preferences') -Encoding utf8NoBOM
        $env:CRA_HOSTED_PROFILE_LOAD_CHECK = '1'
    }
    if ($Privacy) { $env:CRA_HOSTED_PRIVACY_CHECK = '1' }
    if ($SecureDNS) { $env:CRA_HOSTED_DNS_CHECK = '1' }
    if ($Find) { $env:CRA_HOSTED_FIND_CHECK = '1' }
    if ($Fullscreen -or $NestedWindowFullscreen) { $env:CRA_HOSTED_FULLSCREEN_CHECK = '1' }
    if ($NestedWindowFullscreen) { $env:CRA_HOSTED_NESTED_FULLSCREEN_CHECK = '1' }
    if ($LinkMenu) { $env:CRA_HOSTED_LINK_MENU_CHECK = '1' }
    if ($Appearance) { $env:CRA_HOSTED_APPEARANCE_CHECK = '1' }
    if ($PageBackground) { $env:CRA_HOSTED_PAGE_BACKGROUND_CHECK = '1' }
    if ($BlockedPopups) { $env:CRA_HOSTED_BLOCKED_POPUPS_CHECK = '1' }
    if ($VideoPictureInPicture) { $env:CRA_HOSTED_VIDEO_PIP_CHECK = '1' }
    if ($ExtensionSettings) { $env:CRA_HOSTED_EXTENSION_SETTINGS_CHECK = '1' }
    if ($Editing) { $env:CRA_HOSTED_EDIT_CHECK = '1' }
    if ($Commands) { $env:CRA_HOSTED_COMMAND_CHECK = '1' }
    if ($PageScript) { $env:CRA_HOSTED_PAGE_SCRIPT_CHECK = '1' }
    if ($Zoom) { $env:CRA_HOSTED_ZOOM_CHECK = '1' }
    if ($Print) { $env:CRA_HOSTED_PRINT_CHECK = '1' }
    if ($DevTools) { $env:CRA_HOSTED_DEVTOOLS_CHECK = '1' }
    if ($BrowserDiagnostics) { $env:CRA_HOSTED_BROWSER_DIAGNOSTICS_CHECK = '1' }
    if ($WindowlessPageWatch) { $env:CRA_HOSTED_WINDOWLESS_WATCH_CHECK = '1' }
    if ($MediaSession) { $env:CRA_HOSTED_MEDIA_SESSION_CHECK = '1' }
    if ($IncognitoSession) { $env:CRA_HOSTED_INCOGNITO_SESSION_CHECK = '1' }
    if ($TabMenu) { $env:CRA_HOSTED_TAB_MENU_CHECK = '1' }
    if ($History) { $env:CRA_HOSTED_HISTORY_CHECK = '1' }
    if ($WebsiteRules) { $env:CRA_HOSTED_WEBSITE_RULES_CHECK = '1' }
    if ($InstalledWebApps) { $env:CRA_HOSTED_WEB_APPS_CHECK = '1' }
    if ($Adoption) { $env:CRA_HOSTED_ADOPTION_CHECK = '1' }
    if ($Translation) {
        $env:CRA_HOSTED_TRANSLATION_CHECK = '1'
        # Chromium suppresses the menu without a configured key. This fixture
        # only checks local state and command delivery, so it needs no credential.
        $env:GOOGLE_API_KEY = 'cra-local-translation-ui-proof'
    }
    if ($Relaunch) { $env:CRA_HOSTED_RELAUNCH_CHECK = '1' }
    $env:CRA_DATA_DIR = $profile
    $env:CRA_HOSTED_COMPONENT_ROOT = $result
    $env:CRA_HOSTED_COMPONENT_VERSION = $EngineVersion
    $launcher = Start-Process -FilePath $launcherPath -WorkingDirectory $app -ArgumentList "$base/first" -PassThru
    $deadline = (Get-Date).AddSeconds(85)
    $relaunchSent = $false
    $sandboxVerified = $false
    $focused = $false
    $linkMenuInvoked = $false
    $tabMenuInvocations = 0
    $translationMenuInvoked = $false
    $confirmedCommands = @{}
    $cancelledPrintPrompts = @{}
    $closingPrintPrompts = @{}
    while ((Get-Date) -lt $deadline) {
        if (!$browser) {
            $children = Get-CimInstance Win32_Process -Filter "ParentProcessId = $($launcher.Id) AND Name = 'CraHost.exe'"
            foreach ($candidate in $children) {
                if ($candidate.ExecutablePath -ieq $hostPath) {
                    $browser = [Diagnostics.Process]::GetProcessById($candidate.ProcessId)
                    $null = $browser.Handle # Preserve the original handle after process exit.
                    break
                }
            }
            if (!$launcher.HasExited) {
                $launchError = [CraRendererSandbox]::LaunchError([uint32]$launcher.Id)
                if ($launchError) { throw "Cra.exe reported: $launchError" }
            }
            if ($launcher.HasExited -and $launcher.ExitCode -ne 0) { throw "Cra.exe exited with $($launcher.ExitCode)." }
        } elseif ($browser.HasExited) { break }
        elseif (!$focused) {
            $focused = [CraRendererSandbox]::Focus([uint32]$browser.Id)
            if ($focused) {
                Add-Content -LiteralPath (Join-Path $result 'supervisor.log') -Value 'PASS Maximized Cra is foreground on the primary Windows desktop'
            }
        }
        elseif (!$sandboxVerified -and (Test-Path -LiteralPath (Join-Path $result 'sandbox.request'))) {
            $reportedID = [int](Get-Content -LiteralPath (Join-Path $result 'browser.pid') -Raw)
            if ($reportedID -ne $browser.Id) { throw 'The startup receipt does not belong to the production launcher child.' }
            $renderers = @(Get-CimInstance Win32_Process -Filter "ParentProcessId = $($browser.Id) AND Name = 'CraHost.exe'" |
                Where-Object { $_.ExecutablePath -ieq $hostPath -and $_.CommandLine -match '(?:^|\s|\")--type=renderer(?:\s|\"|$)' })
            if ($renderers.Count) {
                $tokens = @(foreach ($renderer in $renderers) {
                    if ($renderer.CommandLine -match '--(?:no-sandbox|disable-renderer-sandbox)(?:\W|$)') {
                        throw 'The isolated renderer command line contains a sandbox bypass switch.'
                    }
                    $token = [CraRendererSandbox]::Read([uint32]$renderer.ProcessId)
                    if ($token) { $token }
                })
                if ($tokens.Count -eq $renderers.Count) {
                    Add-Content -LiteralPath (Join-Path $result 'supervisor.log') -Value ($tokens | ForEach-Object { "Sandbox token $_" })
                    Set-Content -LiteralPath (Join-Path $result 'sandbox.pass') -Value 'verified' -Encoding ascii -NoNewline
                    $sandboxVerified = $true
                }
            }
        }
        if ($Relaunch -and !$relaunchSent -and (Test-Path -LiteralPath (Join-Path $result 'relaunch.request'))) {
            $secondary = Start-Process -FilePath $launcherPath -WorkingDirectory $app -ArgumentList "$base/external" -PassThru
            $secondary.Dispose()
            $relaunchSent = $true
        }
        if ($LinkMenu -and !$linkMenuInvoked -and $browser -and !$browser.HasExited -and
                (Test-Path -LiteralPath (Join-Path $result 'link-menu.request'))) {
            & powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -File (Join-Path $PSScriptRoot 'invoke-link-menu.ps1') `
                -BrowserPid $browser.Id *> (Join-Path $result 'menu-automation.log')
            $linkMenuInvoked = $true
        }
        if ($Print -and $browser -and !$browser.HasExited) {
            foreach ($key in 'regular', 'little') {
                if ($cancelledPrintPrompts.ContainsKey($key) -or !(Test-Path -LiteralPath (Join-Path $result "print-$key.request"))) { continue }
                $owner = if ($key -eq 'regular') { 'Cra hosted Chromium component verification' } else { 'Cra hosted print little window' }
                if ($closingPrintPrompts.ContainsKey($key)) {
                    if (![CraRendererSandbox]::IsWindow($closingPrintPrompts[$key])) {
                        $cancelledPrintPrompts[$key] = $true
                        Add-Content -LiteralPath (Join-Path $result 'supervisor.log') -Value "PASS Native Print dialog owned by $owner closed after Cancel"
                        Set-Content -LiteralPath (Join-Path $result "print-$key.pass") -Value 'cancelled' -Encoding ascii -NoNewline
                    }
                    continue
                }
                $printProcesses = @([uint32]$browser.Id)
                $printProcesses += @(Get-CimInstance Win32_Process -Filter "ParentProcessId = $($browser.Id) AND Name = 'CraHost.exe'" |
                    Where-Object { $_.ExecutablePath -ieq $hostPath -and $_.CommandLine -match '(?:^|\s|")--utility-sub-type=printing\.mojom\.UnsandboxedPrintBackendHost(?:\s|")' } |
                    ForEach-Object { [uint32]$_.ProcessId })
                $dialog = [CraRendererSandbox]::CancelOwnedPrintDialog([uint32]$browser.Id, [uint32[]]$printProcesses, $owner)
                if ($dialog -eq [IntPtr](-1)) { throw "The verified $key system print dialog had no usable Cancel button." }
                if ($dialog -ne [IntPtr]::Zero) { $closingPrintPrompts[$key] = $dialog }
            }
        }
        if ($Commands -and $browser -and !$browser.HasExited) {
            foreach ($command in 'task-manager', 'cast') {
                if (!$confirmedCommands.ContainsKey($command) -and (Test-Path -LiteralPath (Join-Path $result "$command.request"))) {
                    $title = [CraRendererSandbox]::VerifyBrowserCommand([uint32]$browser.Id, $command)
                    if ($title) {
                        $confirmedCommands[$command] = $title
                        Add-Content -LiteralPath (Join-Path $result 'supervisor.log') -Value "PASS Visible Chromium window for $command ($title)"
                        Set-Content -LiteralPath (Join-Path $result "$command.pass") -Value $title -Encoding ascii -NoNewline
                    }
                }
            }
        }
        if ($TabMenu -and $browser -and !$browser.HasExited -and $tabMenuInvocations -lt 2) {
            $request = Join-Path $result "tab-menu-$tabMenuInvocations.request"
            if (Test-Path -LiteralPath $request) {
                $title = (Get-Content -LiteralPath $request -Raw).Trim()
                & powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -File (Join-Path $PSScriptRoot 'invoke-link-menu.ps1') `
                    -BrowserPid $browser.Id -ItemName $title *> (Join-Path $result "tab-menu-$tabMenuInvocations.log")
                $tabMenuInvocations++
            }
        }
        if ($Translation -and !$translationMenuInvoked -and $browser -and !$browser.HasExited -and
                (Test-Path -LiteralPath (Join-Path $result 'translation-menu.request'))) {
            & powershell.exe -NoProfile -NonInteractive -WindowStyle Hidden -File (Join-Path $PSScriptRoot 'invoke-link-menu.ps1') `
                -BrowserPid $browser.Id -ItemName 'Translate to English' *> (Join-Path $result 'translation-menu-automation.log')
            $translationMenuInvoked = $true
        }
        Start-Sleep -Milliseconds 350
    }
    if (!$browser -or !$browser.HasExited) { throw 'The launched browser did not return before the desktop test timeout.' }
    if ($browser.ExitCode -ne 0) { throw "The browser process returned $($browser.ExitCode)." }
    if (!$sandboxVerified -or !(Select-String -LiteralPath (Join-Path $result 'component.log') -Pattern '^PASS framework integration finished$' -Quiet)) {
        throw 'The browser exited without the screenshot, navigation and verified-sandbox result.'
    }
    if ($PluginFetch -and ((Test-Path -LiteralPath (Join-Path $result 'plugin.redirect-followed')) -or
            !(Select-String -LiteralPath (Join-Path $result 'component.log') -Pattern '^PASS Live profile plugin fetch check completed$' -Quiet) -or
            !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS Original Favorite Preview API and Gmail parser' -Quiet))) {
        throw 'The live profile fetch checks failed or a plugin followed a redirect.'
    }
    if ($SecureDNS -and !(Select-String -LiteralPath (Join-Path $result 'component.log') -Pattern '^PASS Original Secure DNS setting changed and restored Chromium Local State' -Quiet)) {
        throw 'The original Secure DNS settings did not pass on the live browser.'
    }
    if ($Fullscreen -and !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS Original tab-leave exitFullscreen restored' -Quiet)) {
        throw 'The browser did not report an actual HTML fullscreen entry and native tab-leave exit.'
    }
    if ($NestedWindowFullscreen -and !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS View fullscreen exit released Chromium first' -Quiet)) {
        throw 'The browser did not verify independent and combined fullscreen restoration.'
    }
    if ($WebsiteRules) {
        foreach ($marker in 'PASS Original Websites settings', 'PASS Original domain blocker') {
            if (!(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch $marker -Quiet)) {
                throw "Missing website rules verification: $marker"
            }
        }
        foreach ($step in 0..4) {
            $request = Select-String -LiteralPath (Join-Path $result 'fixture.log') -SimpleMatch "GET /filter-resource-$step HTTP" -Quiet
            if ($request -ne ($step -in @(0, 2, 4))) { throw "Unexpected request at domain blocker trial $step" }
        }
    }
    if ($InstalledWebApps -and !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS Installed web app profile isolation' -Quiet)) {
        throw 'The real Chromium web app did not install, open, and remove in its isolated profile.'
    }
    if ($History -and !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS Shared command bar history query' -Quiet)) {
        throw 'Live history search and deletion did not pass on both isolated profiles.'
    }
    if ($TabMenu -and ($tabMenuInvocations -ne 2 -or !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS Original LinkMenu received' -Quiet))) {
        throw 'Both foreground and background choices must reach the original tab delegate.'
    }
    if ($LinkMenu -and (!$linkMenuInvoked -or !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS Native Chromium Little Window context action' -Quiet))) {
        throw 'The owned Chromium menu selection did not reach the original delegate.'
    }
    if ($IncognitoSession -and !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS Private pages shared session storage' -Quiet)) {
        throw 'Private profile session lifetime verification failed.'
    }
    if ($DevTools -and !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS Native bundled DevTools' -Quiet)) {
        throw 'The selected pages did not open, inspect and close their bundled DevTools and source maps.'
    }
    if ($Print -and ($cancelledPrintPrompts.Count -ne 2 -or !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS Original Print opened' -Quiet))) {
        throw 'Both selected documents must open and cancel their owned system print dialog.'
    }
    if ($Zoom -and !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS Ctrl+Plus, native View Zoom In, and Ctrl+0' -Quiet)) {
        throw 'The native zoom shortcuts, View menu and renderer scale checks did not pass.'
    }
    if ($PageScript -and !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS Original page JavaScript' -Quiet)) {
        throw 'The hosted main-world script and capture-state checks did not pass.'
    }
    if ($Commands -and $confirmedCommands.Count -ne 2) {
        throw 'The original actions must open both visible Chromium command windows.'
    }
    if ($Editing -and !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS Original edit actions reached' -Quiet)) {
        throw 'The responder-chain edit commands did not pass on the visible browser and text field.'
    }
    if ($Translation -and (!$translationMenuInvoked -or !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS Native Chromium Translate context command' -Quiet))) {
        throw 'The owned Chromium translation menu selection did not reach the original delegate.'
    }
    if ($ExtensionSettings -and !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS The original extension settings API' -Quiet)) {
        throw 'The live extension settings check did not pass.'
    }
    if ($VideoPictureInPicture -and !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS The original video Picture in Picture action' -Quiet)) {
        throw 'The live video Picture in Picture check did not pass.'
    }
    if ($BlockedPopups -and ((Test-Path -LiteralPath (Join-Path $result 'blocked-popup.requested')) -or
        !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS Chromium reported its blocked popup' -Quiet))) {
        throw 'The live popup settings or blocked request verification did not pass.'
    }
    if ($PageBackground -and !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS Chromium reported original page backgrounds' -Quiet)) {
        throw 'The live page background check did not pass.'
    }
    if ($Appearance -and !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS Website appearance changed Blink' -Quiet)) {
        throw 'The native website appearance media query and profile round trip did not pass.'
    }
    if ($MediaSession -and !(Select-String -LiteralPath (Join-Path $result 'component.log') -SimpleMatch 'PASS Chromium media session drove original' -Quiet)) {
        throw 'The requested hosted media session probe did not complete. Build the component with -CheckMediaSession.'
    }
    Set-Content -LiteralPath (Join-Path $result 'success') -Value 'browser exited normally'
} catch {
    Add-Content -LiteralPath (Join-Path $result 'supervisor.log') -Value $_.Exception.Message
    throw
} finally {
    # These handles are scoped to the two processes launched by this fixture
    # and the verified child of that specific launcher in its staged folder.
    foreach ($process in $browser, $launcher, $fixture) {
        if ($process) {
            if (!$process.HasExited) { $process.Kill() }
            $process.Dispose()
        }
    }
    if ($tls -and (Test-Path -LiteralPath $tls)) { Remove-Item -LiteralPath $tls -Recurse -Force }
}
