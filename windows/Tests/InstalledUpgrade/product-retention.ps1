# Runs only after run-installed.ps1 validates the disposable standard account,
# the isolated installer, and its fresh data directory.
$script:ProductStage=@{initial=0; replacement=2}
$script:ProductNextProbe=@{}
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

function Test-CraProductSelection([string] $label,[string] $url,[string] $title,[string] $log,[switch] $ReadWindow) {
    $selected=[regex]::Escape("selected tab $($label): $url") + '\r?$'
    $rendered=[regex]::Escape("page eval $($label): $title") + '\r?$'
    $windowReady=!$ReadWindow -or (
        $log.Contains("today order $($label): $productSecond | $($plan.url)") -and
        $log -match "(?m)window state $($label): main\d+.*visible=1.*sidebar=right")
    if ($windowReady -and $log -cmatch "(?m)$selected" -and $log -cmatch "(?m)$rendered") { return $true }

    $now=[DateTime]::UtcNow
    if (!$script:ProductNextProbe.ContainsKey($label) -or $now -ge $script:ProductNextProbe[$label]) {
        $commands=@("cra://debug?selectedTab=$label", "cra://debug?pageEval=$label&js=document.title")
        if ($ReadWindow) {
            $commands+=@("cra://debug?todayOrder=$label", "cra://debug?windowState=$label", 'cra://debug?checkStore=1')
        }
        Add-Content -LiteralPath $productCommandFile $commands
        $script:ProductNextProbe[$label]=$now.AddSeconds(1)
    }
    return $false
}

function Update-CraProductRetention([string] $phase,[int] $browserID,[bool] $renderersVerified) {
    $stage=$script:ProductStage[$phase]
    if ($stage -ge 5) { return $true }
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
    if (!$renderersVerified) { return $false }
    if ($log -match 'fault: sidebar:') { throw "The original sidebar store reported a fault during $phase." }
    $label="installed-$phase"
    if ($stage -eq 2) {
        $snapshot=Read-CraProductState
        if (!$snapshot -or !(Test-CraProductSelection "$label-start" $productSecond 'Cra DOM second' $log -ReadWindow)) { return $false }
        if ($phase -eq 'initial') { $script:RetainedProductState=$snapshot }
        elseif ($snapshot -cne $script:RetainedProductState) {
            throw 'The updated original Cra instance restored different tab, space, window or setting identities.'
        }
        Add-Content -LiteralPath $productCommandFile 'cra://action/nextTab'
        $script:ProductStage[$phase]=3
        return $false
    }
    if ($stage -eq 3) {
        if (!(Test-CraProductSelection "$label-alternate" $plan.url 'Cra DOM first' $log)) { return $false }
        Add-Content -LiteralPath $productCommandFile 'cra://action/previousTab'
        $script:ProductStage[$phase]=4
        return $false
    }
    if (!(Test-CraProductSelection "$label-returned" $productSecond 'Cra DOM second' $log)) { return $false }
    $snapshot=Read-CraProductState
    if (!$snapshot) { return $false }
    if ($snapshot -cne $script:RetainedProductState) {
        throw "The original Cra instance changed retained identities after switching tabs during $phase."
    }

    $evidence=Join-Path $result "$phase/component.log"
    $receiptPattern=[regex]::Escape($label) + '-(?:start|alternate|returned):'
    $log -split '\r?\n' | Where-Object { $_ -cmatch $receiptPattern } |
        Set-Content -LiteralPath $evidence
    Add-Content -LiteralPath $evidence 'PASS original main window switched between both live Chromium documents and retained SidebarStore identities'
    $script:ProductStage[$phase]=5
    if ($phase -eq 'replacement') { Add-Content -LiteralPath $productCommandFile 'cra://debug?quit=1' }
    return $true
}
