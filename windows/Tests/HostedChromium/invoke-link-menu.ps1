[CmdletBinding()]
param(
    [Parameter(Mandatory)][int] $BrowserPid,
    [string] $ItemName = 'Open Link in Little Window'
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$automation = [Windows.Automation.AutomationElement]
$owned = New-Object Windows.Automation.PropertyCondition($automation::ProcessIdProperty, $BrowserPid)
$title = New-Object Windows.Automation.PropertyCondition($automation::NameProperty, $ItemName)
$root = $automation::RootElement
$deadline = (Get-Date).AddSeconds(6)
do {
    foreach ($window in $root.FindAll([Windows.Automation.TreeScope]::Children, $owned)) {
        $item = $window.FindFirst([Windows.Automation.TreeScope]::Descendants, $title)
        if ($item -and !$item.Current.IsOffscreen -and $item.Current.IsEnabled) {
            $item.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
            exit 0
        }
    }
    Start-Sleep -Milliseconds 120
} while ((Get-Date) -lt $deadline)
throw "The exact owned Chromium menu item did not become visible: $ItemName"
