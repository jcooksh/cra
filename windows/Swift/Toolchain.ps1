function Initialize-CraSwiftWindowsToolchain {
    if (!(Get-Command cl.exe -ErrorAction SilentlyContinue) -or !(Get-Command dumpbin.exe -ErrorAction SilentlyContinue)) {
        $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
        if (!(Test-Path -LiteralPath $vswhere)) { throw 'Visual Studio C++ Build Tools are required.' }
        $installation = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath |
            Select-Object -First 1
        if (!$installation) { throw 'Install the Visual Studio MSVC x64 build tools and Windows SDK.' }
        Import-Module (Join-Path $installation 'Common7/Tools/Microsoft.VisualStudio.DevShell.dll')
        Enter-VsDevShell -VsInstallPath $installation -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64' | Out-Null
    }
}

function Copy-CraSwiftRuntime([string] $Swift, [string] $Executable, [string] $Destination) {
    $dumpbin = (Get-Command dumpbin.exe).Source
    $readobj = @(
        Get-Command llvm-readobj.exe -ErrorAction SilentlyContinue | ForEach-Object Source
        Join-Path (Split-Path $Swift -Parent) 'llvm-readobj.exe'
        Join-Path $env:ProgramFiles 'LLVM/bin/llvm-readobj.exe'
    ) | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    $info = ((& $Swift -print-target-info -target x86_64-unknown-windows-msvc) -join [Environment]::NewLine) | ConvertFrom-Json
    $runtimeVersion = [regex]::Match($info.compilerVersion, 'Swift version (\d+\.\d+(?:\.\d+)?)').Groups[1].Value
    $swiftHome = Join-Path $env:LOCALAPPDATA 'Programs/Swift'
    $runtimeDirectories = @(
        Join-Path $swiftHome "Runtimes/$runtimeVersion/usr/bin"
        Join-Path $env:ProgramFiles 'Swift/runtime-development/usr/bin'
        $info.paths.runtimeLibraryPaths
        Split-Path $Swift -Parent
        $env:PATH -split ';' | Where-Object { $_ -match '[\\/]Swift[\\/]' }
        if ($env:VCToolsRedistDir) {
            Get-ChildItem (Join-Path $env:VCToolsRedistDir 'x64') -Directory -ErrorAction SilentlyContinue |
                Where-Object Name -Like 'Microsoft.VC*.CRT' | ForEach-Object FullName
        }
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) } | Select-Object -Unique

    $pending = [Collections.Generic.Queue[string]]::new()
    $visited = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $pending.Enqueue($Executable)
    foreach ($dll in Get-ChildItem -LiteralPath $Destination -Filter '*.dll' -File) {
        if ($visited.Add($dll.Name)) { $pending.Enqueue($dll.FullName) }
    }
    while ($pending.Count -gt 0) {
        $binary = $pending.Dequeue()
        $PSNativeCommandUseErrorActionPreference = $false
        $dump = & $dumpbin /nologo /dependents $binary 2>&1
        $status = $LASTEXITCODE
        $pattern = '^\s+([\w.+-]+\.dll)\s*$'
        if ($status -eq 1328 -and $readobj) {
            # DUMPBIN rejects valid LLVM COFF images with long section names (LNK1328).
            Write-Host "Inspecting $([IO.Path]::GetFileName($binary)) with LLVM after DUMPBIN LNK1328."
            $dump = & $readobj --coff-imports $binary 2>&1
            $status = $LASTEXITCODE
            $pattern = '^\s+Name:\s+([\w.+-]+\.dll)\s*$'
        }
        if ($status -ne 0) { throw "Cannot inspect dependencies in $binary ($status): $($dump -join ' ')" }
        foreach ($line in $dump) {
            if ($line -notmatch $pattern) { continue }
            $name = $Matches[1]
            if ($name -eq 'Microsoft.WindowsAppRuntime.dll' -and
                [IO.Path]::GetFileName($binary) -eq 'Microsoft.WindowsAppRuntime.Bootstrap.dll') {
                # Microsoft's bootstrapper delay-loads this DLL from the registered App Runtime framework.
                continue
            }
            if (!$visited.Add($name) -or $name -match '^(api-ms-|ext-ms-)') { continue }
            $staged = Join-Path $Destination $name
            $runtime = $runtimeDirectories | ForEach-Object { Join-Path $_ $name } |
                Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
            if ($runtime) {
                Copy-Item -LiteralPath $runtime -Destination $staged
                $pending.Enqueue($staged)
            } elseif (!(Test-Path -LiteralPath (Join-Path ([Environment]::SystemDirectory) $name))) {
                throw "Could not find app-local runtime dependency $name imported by $binary."
            }
        }
    }
}

function Get-CraSwiftCoreSources([string] $Root) {
    $core = Join-Path $root 'Packages/CraCore/Sources/CraCore'
    @(
        'ArchiveLimit', 'CloseSuccessor', 'DesktopSidebar', 'SidebarDocument', 'SidebarEdits', 'ProfileAutoArchive',
        'SpaceTheme', 'ThemeTones', 'SpaceIcon', 'FaviconKey', 'FolderSymbol', 'LiveFolderModel',
        'LiveFolderPluginConfiguration', 'LiveFolderPluginOutput', 'TabCustomIcon', 'GitLabLiveClient',
        'LiveFolderPlugin', 'Boost', 'TypedURL', 'ChromePageAddress', 'IDNDisplay', 'SearchEngine', 'PinnedNavigation',
        'DesktopSidebarImport', 'LegacyWindowsSidebarMigration', 'AppLinks', 'ArcSidebarReader', 'ArcSpaceIcon', 'ArcThemeImport',
        'BookmarksHTML', 'ChromiumImportData', 'ExtensionProfiles', 'ImportedAddress', 'ImportReport',
        'DesktopCommandBar', 'CommandBarInput', 'CommandBarRanking', 'CommandBarScore',
        'CommandBarDedupe', 'CommandBarRowWindow', 'CommandBarSpaceRow', 'CommandBarProfileScope',
        'CommandBarSelectionKeys', 'DateComparison', 'HistoryEntry', 'PermissionAsk', 'PermissionPrompt'
    ) | ForEach-Object { Join-Path $core "$_.swift" }
}
