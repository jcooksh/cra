#Requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $CheckoutRoot,
    [ValidatePattern('^[A-Za-z0-9_-]+$')][string] $OutputName = 'CraWindows',
    [ValidateRange(1, 128)][int] $Jobs = 6,
    [switch] $Plan
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$root = (Get-Item -LiteralPath $CheckoutRoot).FullName
$repo = Split-Path $PSScriptRoot -Parent
$source = Join-Path $root 'src'
$patcher = Join-Path $repo 'engine/chromium/apply-patches.py'
$pythonCommand = Get-Command python3.bat -ErrorAction SilentlyContinue
if (!$pythonCommand) { $pythonCommand = Get-Command python.exe -ErrorAction Stop }
$python = $pythonCommand.Source

$configuration = & (Join-Path $PSScriptRoot 'check-chromium.ps1') -CheckoutRoot $root -VerifyCheckout
if ($Plan) {
    & $python $patcher $source --windows --dry-run
    return
}

$lock = [IO.File]::Open((Join-Path $root '.cra-engine-build.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
$previousToolchain = $env:DEPOT_TOOLS_WIN_TOOLCHAIN
$previousUpdates = $env:DEPOT_TOOLS_UPDATE
$previousVisualStudio = $env:vs2026_install
try {
    $env:DEPOT_TOOLS_WIN_TOOLCHAIN = '0'
    $env:DEPOT_TOOLS_UPDATE = '0'
    $env:vs2026_install = $configuration.VisualStudio
    & $python $patcher $source --windows | Out-Host

    $output = "out/$OutputName"
    $directory = Join-Path $source $output
    $null = New-Item -ItemType Directory -Path $directory -Force
    $argsPath = Join-Path $directory 'args.gn'
    $argsText = @'
target_os = "win"
target_cpu = "x64"
is_debug = false
is_component_build = false
use_remoteexec = false
symbol_level = 0
blink_symbol_level = 0
v8_symbol_level = 0
'@
    if (!(Test-Path -LiteralPath $argsPath) -or (Get-Content -LiteralPath $argsPath -Raw).TrimEnd() -cne $argsText) {
        Set-Content -LiteralPath $argsPath -Value $argsText -Encoding utf8NoBOM
    }

    $installation = $configuration.VisualStudio
    Import-Module (Join-Path $installation 'Common7/Tools/Microsoft.VisualStudio.DevShell.dll')
    Enter-VsDevShell -VsInstallPath $installation -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64' | Out-Null
    Push-Location -LiteralPath $source
    try {
        & (Join-Path $source 'buildtools/win/gn.exe') gen $output | Out-Host
        & autoninja.bat -C $output -j $Jobs chrome | Out-Host
    } finally {
        Pop-Location
    }

    foreach ($file in 'chrome.exe', 'chrome.dll', 'chrome_elf.dll') {
        if (!(Test-Path -LiteralPath (Join-Path $directory $file) -PathType Leaf)) {
            throw "The Chromium build did not produce $file."
        }
    }
    [pscustomobject]@{
        ChromiumTag = $configuration.ChromiumTag
        ChromiumRevision = $configuration.ChromiumRevision
        EngineDirectory = $directory
        HostExecutable = Join-Path $directory 'chrome.exe'
    }
} finally {
    $env:DEPOT_TOOLS_WIN_TOOLCHAIN = $previousToolchain
    $env:DEPOT_TOOLS_UPDATE = $previousUpdates
    $env:vs2026_install = $previousVisualStudio
    $lock.Dispose()
}
