#Requires -Version 7.4
[CmdletBinding()]
param([Parameter(Mandatory)][string] $OutputDirectory)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-StrictMode -Version Latest
. (Join-Path $PSScriptRoot 'SwiftToolchain.ps1')

$repo = Split-Path $PSScriptRoot -Parent
$output = [IO.Path]::GetFullPath($OutputDirectory)
$null = New-Item -ItemType Directory -Path $output -Force
$swift = Find-CraSwiftCompiler
$exe = Join-Path $output 'CraFilterHost.exe'
& $swift -target x86_64-unknown-windows-msvc -swift-version 5 -whole-module-optimization `
    -emit-executable -o $exe (Join-Path $PSScriptRoot 'FilterHost/main.swift') `
    (Join-Path $repo 'Sources/Cra/Services/ChromiumFilterMessageHost.swift')
Copy-CraSwiftRuntime $swift $exe $output
Write-Host "Built the Cra filter native-messaging host at $exe."
