# Runs only after run-installed.ps1 validates the disposable standard account,
# the isolated installer, and its fresh data directory.
$script:ProductStage=@{initial=0; replacement=0}
$script:RetainedProductState=$null
$productCommandFile=Join-Path $result 'product.commands'
$productLog=Join-Path $profile 'cra.log'
$productSpace='Installed Upgrade Space'
$productSecond=[Uri]::new([Uri]$plan.url,'/second').AbsoluteUri
$env:CRA_COMMAND_FILE=$productCommandFile
# Let original startup and the command-file observer establish the test data.
# The update must still happen automatically, without an update command.
$env:CRA_UPDATE_IDLE_SECONDS='30'

function Read-CraProductState {
    $paths=@('sidebar.json','windows.json','settings.json' | ForEach-Object { Join-Path $profile $_ })
    if (@($paths | Where-Object { !(Test-Path -LiteralPath $_ -PathType Leaf) }).Count) { return }
    $sidebar=Get-Content -LiteralPath $paths[0] -Raw | ConvertFrom-Json
    $windows=Get-Content -LiteralPath $paths[1] -Raw | ConvertFrom-Json
    $settings=Get-Content -LiteralPath $paths[2] -Raw | ConvertFrom-Json
    $space=$sidebar.spaces | Where-Object title -CEQ $productSpace | Select-Object -First 1
    if (!$space) { return }
    $today=$sidebar.items | Where-Object id -EQ $space.todayContainerID | Select-Object -First 1
    if (@($today.children).Count -ne 2) { return }
    $tabs=@(foreach ($id in $today.children) { $sidebar.items | Where-Object id -EQ $id | Select-Object -First 1 })
    if ($tabs.Count -ne 2 -or $tabs[0].data.tab._0.url -cne $productSecond -or $tabs[1].data.tab._0.url -cne $plan.url) { return }
    $win=$windows.windows | Where-Object focusedSpaceID -EQ $space.id | Select-Object -First 1
    if (!$win -or $win.isIncognito -or $settings.sidebarSide -cne 'right' -or $settings.tabHeight -ne 37) { return }
    $selected=@($win.selectedTabPerSpace)
    $i=[Array]::IndexOf($selected,$space.id)
    if ($i -lt 0 -or $i + 1 -ge $selected.Count -or $selected[$i+1] -ne $tabs[0].id) { return }
    [ordered]@{ space=$space.id; orderedSpaces=@($sidebar.spaceOrder); window=$win.id; tabs=@($today.children);
        selected=$tabs[0].id; side=$settings.sidebarSide; height=$settings.tabHeight } | ConvertTo-Json -Depth 4 -Compress
}

function Update-CraProductRetention([string] $phase,[int] $browserID,[bool] $renderersVerified) {
    $stage=$script:ProductStage[$phase]
    if ($stage -ge 3) { return $true }
    if (!(Test-Path -LiteralPath $productLog -PathType Leaf)) { return $false }
    # The current launch wrote this marker after it opened the actual command file.
    $log=Get-Content -LiteralPath $productLog -Raw
    if (!$log.Contains("pid $browserID reads commands from CRA_COMMAND_FILE")) { return $false }
    if ($phase -eq 'initial' -and $stage -eq 0) {
        Add-Content -LiteralPath $productCommandFile @(
            'cra://debug?spacesMenuChange=add&title=Installed%20Upgrade%20Space',
            'cra://debug?sidebarSide=right', 'cra://debug?tabHeight=37')
        $script:ProductStage[$phase]=1
        return $false
    }
    if ($phase -eq 'initial' -and $stage -eq 1) {
        $sidebarPath=Join-Path $profile 'sidebar.json'
        if (!(Test-Path -LiteralPath $sidebarPath -PathType Leaf)) { return $false }
        $sidebar=Get-Content -LiteralPath $sidebarPath -Raw | ConvertFrom-Json
        $space=$sidebar.spaces | Where-Object title -CEQ $productSpace | Select-Object -First 1
        if (!$space) { return $false }
        Add-Content -LiteralPath $productCommandFile @(
            "cra://open?space=$($space.id)&url=$([uri]::EscapeDataString($plan.url))",
            "cra://open?space=$($space.id)&url=$([uri]::EscapeDataString($productSecond))")
        $script:ProductStage[$phase]=2
        return $false
    }
    $snapshot=Read-CraProductState
    if (!$snapshot -or !$renderersVerified) { return $false }
    $label="installed-$phase"
    if ($stage -lt 2 -or !$log.Contains("today order ${label}:")) {
        Add-Content -LiteralPath $productCommandFile @(
            "cra://debug?todayOrder=$label", "cra://debug?selectedTab=$label", "cra://debug?windowState=$label",
            'cra://debug?checkStore=1')
        $script:ProductStage[$phase]=2
        return $false
    }
    if (!$log.Contains("today order ${label}: $productSecond | $($plan.url)") -or
        !$log.Contains("selected tab ${label}: $productSecond") -or
        $log -notmatch "(?m)window state ${label}: main\d+.*visible=1.*sidebar=right" -or
        $log -match 'fault: sidebar:') { return $false }
    $evidence=Join-Path $result "$phase/component.log"
    if ($phase -eq 'initial') { $script:RetainedProductState=$snapshot }
    elseif (!$script:RetainedProductState -or $snapshot -cne $script:RetainedProductState) {
        throw 'The updated original Cra instance restored different tab, space, window or setting identities.'
    }
    $log -split '\r?\n' | Where-Object { $_.Contains("$label" + ':') } | Set-Content -LiteralPath $evidence
    Add-Content -LiteralPath $evidence 'PASS original SidebarStore data and live window agreed'
    $script:ProductStage[$phase]=3
    if ($phase -eq 'replacement') { Add-Content -LiteralPath $productCommandFile 'cra://debug?quit=1' }
    return $true
}
