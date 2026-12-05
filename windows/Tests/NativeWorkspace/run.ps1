# Run from a Visual Studio developer PowerShell on Windows.
[CmdletBinding()]
param([Parameter(Mandatory)][string] $ResultDirectory)

$ErrorActionPreference = 'Stop'
$stage = [IO.Directory]::CreateDirectory($ResultDirectory).FullName
$hostSource = Join-Path $PSScriptRoot '../../Frameworks/WinHost'
$probe = Join-Path $stage 'CraWorkspaceProbe.exe'
Push-Location $stage
try {
    & cl /nologo /std:c++17 /EHsc /W4 /WX /utf-8 "/I$hostSource" (Join-Path $PSScriptRoot 'test.cpp') (Join-Path $hostSource 'WinWorkspace.cpp') advapi32.lib user32.lib uuid.lib "/Fe$probe"
    if ($LASTEXITCODE -ne 0) { throw "Native workspace fixture failed to build ($LASTEXITCODE)." }
} finally {
    Pop-Location
}
& (Join-Path $PSScriptRoot '../run-on-desktop.ps1') -Executable $probe -ResultDirectory $stage -Console
