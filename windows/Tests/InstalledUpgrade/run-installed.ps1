#Requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $Setup,
    [Parameter(Mandatory)][string] $ResultDirectory,
    [Parameter(Mandatory)][string] $ExpectedAccountSID
)

$ErrorActionPreference='Stop'; $PSNativeCommandUseErrorActionPreference=$true; $ProgressPreference='SilentlyContinue'
$account=[Security.Principal.WindowsIdentity]::GetCurrent()
if ($account.User.Value -cne $ExpectedAccountSID -or $account.IsSystem) { throw 'Run only under the authorized disposable test account.' }
$result=(Get-Item -LiteralPath $ResultDirectory).FullName
$setup=(Get-Item -LiteralPath $Setup).FullName
if ([IO.Path]::GetFileName($setup) -cnotmatch '^Cra\.IsolatedUpgrade\.[A-Za-z0-9.]+-win-x64-Setup\.exe$') { throw 'A disposable Cra upgrade installer is required.' }
$plan=Get-Content -LiteralPath (Join-Path $result 'upgrade-plan.json') -Raw | ConvertFrom-Json
if ($plan.versionA -cne '0.0.101' -or $plan.versionB -cne '0.0.102' -or $plan.url -cnotmatch '^http://127\.0\.0\.1:[0-9]{1,5}/first$') { throw 'The test plan does not match the disposable releases.' }
$install=Join-Path $env:LOCALAPPDATA ('Cra.IsolatedUpgrade.' + [guid]::NewGuid().ToString('N'))
$profile=Join-Path $result 'profile'
if (Test-Path -LiteralPath $profile) { throw 'This test requires a fresh profile.' }
$env:CRA_DATA_DIR=$profile
$env:CRA_HOSTED_COMPONENT_ROOT=$result
$env:CRA_UPDATE_IDLE_SECONDS='1'
if ($plan.fullProduct) { . (Join-Path $PSScriptRoot 'product-retention.ps1') }
foreach ($phase in 'initial','replacement') { $null=New-Item -ItemType Directory -Path (Join-Path $result $phase) }
$installLog=Join-Path $result 'installer.log'
$installer=Start-Process -FilePath $setup -ArgumentList ('--silent --installto "{0}" --log "{1}"' -f $install,$installLog) -Wait -PassThru
if ($installer.ExitCode -ne 0) { throw "The actual Velopack installer returned $($installer.ExitCode)." }
$build=Join-Path $install 'current'
$browserPath=(Get-Item -LiteralPath (Join-Path $build 'CraHost.exe')).FullName
$engineVersion=(Get-Item -LiteralPath $browserPath).VersionInfo
$env:CRA_HOSTED_COMPONENT_VERSION='{0}.{1}.{2}.{3}' -f $engineVersion.FileMajorPart,$engineVersion.FileMinorPart,$engineVersion.FileBuildPart,$engineVersion.FilePrivatePart
function Assert-Version([string] $expected) {
    $manifest=[xml](Get-Content -LiteralPath (Join-Path $build 'sq.version') -Raw)
    if ($manifest.package.metadata.version -ne $expected) { throw "Expected installed version $expected." }
}
function Assert-ProductBuild($product) {
    $hash=(Get-FileHash -LiteralPath (Join-Path $build 'CraApp.dll') -Algorithm SHA256).Hash
    if ($hash -cne $product.sha256) { throw "Installed application does not match the Windows build from $($product.commit)." }
    Add-Content -LiteralPath (Join-Path $result 'supervisor.log') "PASS installed upstream $($product.commit), CraApp.dll SHA256 $hash"
}
Assert-Version $plan.versionA
if ($plan.fullProduct) { Assert-ProductBuild $plan.products.initial }
Add-Content (Join-Path $result 'supervisor.log') "PASS Velopack setup installed version $($plan.versionA) under the disposable test account"

# CRA_SHARED_RENDERER_CHECKS
function Wait-ForBrowser([string] $phase, [int] $priorPID) {
    $evidence=Join-Path $result $phase
    $deadline=(Get-Date).AddSeconds(250)
    $browser=$null; $focused=$false; $verified=$false; $productVerified=$false
    while ((Get-Date) -lt $deadline) {
        if (!$browser) {
            $entry=Get-CimInstance Win32_Process -Filter "Name = 'CraHost.exe'" |
                Where-Object { $_.ProcessId -ne $priorPID -and $_.ExecutablePath -ieq $browserPath -and $_.CommandLine -match '--cra-hosted-browser(?:\s|$)' } |
                Select-Object -First 1
            if ($entry) { $browser=[Diagnostics.Process]::GetProcessById($entry.ProcessId); $null=$browser.Handle }
        } elseif ($browser.HasExited) { break }
        elseif (!$focused) { $focused=[CraRendererSandbox]::Focus([uint32]$browser.Id) }
        elseif (!$verified -and ($plan.fullProduct -or (Test-Path -LiteralPath (Join-Path $evidence 'sandbox.request')))) {
            if (!$plan.fullProduct) {
                $reported=[int](Get-Content -LiteralPath (Join-Path $evidence 'browser.pid') -Raw)
                if ($browser.Id -ne $reported) { throw 'The component receipt is from a different process.' }
            }
            $renderers=@(Get-CimInstance Win32_Process -Filter "ParentProcessId = $($browser.Id) AND Name = 'CraHost.exe'" |
                Where-Object { $_.ExecutablePath -ieq $browserPath -and $_.CommandLine -match '(?:^|\s|\")--type=renderer(?:\s|\"|$)' })
            if ($renderers.Count) {
                $tokens=@(foreach ($renderer in $renderers) {
                    if ($renderer.CommandLine -match '--(?:no-sandbox|disable-renderer-sandbox)(?:\W|$)') { throw 'Renderer command line altered sandbox policy.' }
                    $token=[CraRendererSandbox]::Read([uint32]$renderer.ProcessId)
                    if ($token) { $token }
                })
                if ($tokens.Count -eq $renderers.Count) {
                    $tokens | ForEach-Object { Add-Content (Join-Path $result 'supervisor.log') "PASS $phase renderer $_" }
                    if (!$plan.fullProduct) {
                        Set-Content -LiteralPath (Join-Path $evidence 'sandbox.pass') -Value verified -NoNewline -Encoding ascii
                    }
                    $verified=$true
                }
            }
        }
        if ($plan.fullProduct -and $browser -and $focused -and !$productVerified) {
            $productVerified=Update-CraProductRetention $phase $browser.Id $verified
        }
        Start-Sleep -Milliseconds 250
    }
    if (!$browser -or !$browser.HasExited -or $browser.ExitCode -ne 0 -or !$verified) { throw "Disposable phase $phase did not complete with sandbox proof and a normal native exit." }
    $transcript=Join-Path $evidence 'component.log'
    if ($plan.fullProduct) {
        if (!$productVerified) { throw "Original application did not complete its live retention check for $phase." }
    } elseif (!(Select-String -LiteralPath $transcript -Pattern '^PASS framework integration finished$' -Quiet)) {
        throw "Incomplete browser receipt for $phase."
    }
    Get-Content -LiteralPath $transcript | Out-Host
    $id=$browser.Id; $browser.Dispose()
    $id
}
$launcher=Start-Process -FilePath (Join-Path $build 'Cra.exe') -WorkingDirectory $build -ArgumentList $plan.url -PassThru
$prior=Wait-ForBrowser initial 0
if (!$plan.fullProduct -and !(Test-Path -LiteralPath (Join-Path $result 'initial/VeloQueueAccepted'))) { throw 'The original automatic update did not queue through Velopack.' }
# Only Velopack's actual restart can provide this replacement receipt.
$null=Wait-ForBrowser replacement $prior
Assert-Version $plan.versionB
if ($plan.fullProduct) { Assert-ProductBuild $plan.products.replacement }
Add-Content (Join-Path $result 'supervisor.log') "PASS Velopack upgraded to and restarted $($plan.versionB)"
Set-Content -LiteralPath (Join-Path $result 'success') -Value 'Verified live installed A-to-B upgrade'
