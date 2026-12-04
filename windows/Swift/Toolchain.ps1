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
        foreach ($line in (& $dumpbin /nologo /dependents $binary)) {
            if ($line -notmatch '^\s+([\w.+-]+\.dll)\s*$') { continue }
            $name = $Matches[1]
            if (!$visited.Add($name) -or $name -match '^(api-ms-|ext-ms-)') { continue }
            $staged = Join-Path $Destination $name
            $runtime = $runtimeDirectories | ForEach-Object { Join-Path $_ $name } |
                Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
            if ($runtime) {
                Copy-Item -LiteralPath $runtime -Destination $staged
                $pending.Enqueue($staged)
            } elseif (!(Test-Path -LiteralPath (Join-Path ([Environment]::SystemDirectory) $name))) {
                throw "Could not find app-local runtime dependency $name."
            }
        }
    }
}

function Get-CraSwiftCoreSources([string] $Root) {
    $core = Join-Path $root 'Packages/CraCore/Sources/CraCore'
    @(
        'ArchiveLimit', 'CloseSuccessor', 'DesktopSidebar', 'SidebarDocument', 'SidebarEdits',
        'SpaceTheme', 'ThemeTones', 'SpaceIcon', 'FaviconKey', 'FolderSymbol', 'LiveFolderModel',
        'LiveFolderPluginConfiguration', 'LiveFolderPluginOutput', 'TabCustomIcon', 'GitLabLiveClient',
        'LiveFolderPlugin', 'Boost', 'TypedURL', 'ChromePageAddress', 'IDNDisplay', 'SearchEngine', 'PinnedNavigation',
        'DesktopSidebarImport', 'LegacyWindowsSidebarMigration', 'AppLinks', 'ArcSidebarReader', 'ArcSpaceIcon', 'ArcThemeImport',
        'BookmarksHTML', 'ChromiumImportData', 'ExtensionProfiles', 'ImportedAddress', 'ImportReport',
        'DesktopCommandBar', 'CommandBarInput', 'CommandBarRanking', 'CommandBarScore',
        'CommandBarDedupe', 'CommandBarRowWindow', 'CommandBarSpaceRow', 'CommandBarProfileScope',
        'CommandBarSelectionKeys', 'DateComparison', 'HistoryEntry'
    ) | ForEach-Object { Join-Path $core "$_.swift" }
}
