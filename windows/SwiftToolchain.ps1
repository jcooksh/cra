function Find-CraSwiftCompiler {
    $swiftCommand = Get-Command swiftc.exe -ErrorAction SilentlyContinue
    $swift = if ($swiftCommand) { $swiftCommand.Source }
    if (!$swift) {
        $locations = @(
            (Join-Path $env:LOCALAPPDATA 'Programs/Swift/Toolchains/*/usr/bin/swiftc.exe')
            (Join-Path $env:ProgramFiles 'Swift/Toolchains/*/usr/bin/swiftc.exe')
        )
        $found = Get-Item -Path $locations -ErrorAction SilentlyContinue | Sort-Object FullName -Descending | Select-Object -First 1
        if (!$found) { throw 'Install the x64 Swift toolchain from https://www.swift.org/install/windows/.' }
        $swift = $found.FullName
    }
    $swift
}

function Build-CraSwiftPackage([string] $Compiler, [string] $Package, [string] $ScratchDirectory, [string[]] $BuildOptions = @()) {
    $driver = Join-Path (Split-Path $Compiler -Parent) 'swift-build.exe'
    if (!(Test-Path -LiteralPath $driver -PathType Leaf)) {
        $driver = (Get-Command swift-build.exe -ErrorAction Stop).Source
    }
    $compilerVersion = [regex]::Match((& $Compiler --version | Out-String), 'Swift version (\d+\.\d+\.\d+)').Groups[1].Value
    $builderVersion = [regex]::Match((& $driver --version | Out-String), 'Swift (\d+\.\d+\.\d+)').Groups[1].Value
    if (!$compilerVersion -or $builderVersion -ne $compilerVersion) {
        throw "Swift Package Manager $builderVersion must match Swift $compilerVersion."
    }
    $arguments = @('--package-path', $Package, '--scratch-path', $ScratchDirectory)
    $previousCompiler = $env:SWIFT_EXEC
    try {
        $env:SWIFT_EXEC = $Compiler
        & $driver @arguments --jobs 4 @BuildOptions | Out-Host
        if ($LASTEXITCODE -ne 0) { throw "SwiftPM failed to build $Package." }
        $binaryDirectory = (& $driver @arguments --show-bin-path | Select-Object -Last 1).Trim()
        if ($LASTEXITCODE -ne 0 -or !$binaryDirectory) { throw "SwiftPM did not locate the build output for $Package." }
        $binaryDirectory
    } finally {
        $env:SWIFT_EXEC = $previousCompiler
    }
}

function Build-CraTranslator([string] $Swift, [string] $Package, [string] $ScratchDirectory) {
    $bin = Build-CraSwiftPackage -Compiler $Swift -Package $Package -ScratchDirectory $ScratchDirectory
    Join-Path $bin 'translate-button-actions.exe'
}

function Copy-CraSwiftRuntime([string] $Swift, [string] $Executable, [string] $Destination) {
    $dumpbin = (Get-Command dumpbin.exe).Source
    $info = ((& $swift -print-target-info -target x86_64-unknown-windows-msvc) -join [Environment]::NewLine) | ConvertFrom-Json
    $version = [regex]::Match($info.compilerVersion, 'Swift version (\d+\.\d+(?:\.\d+)?)').Groups[1].Value
    $directories = @(
        if ($env:SWIFT_RUNTIME_DIR) { $env:SWIFT_RUNTIME_DIR }
        (Join-Path $env:LOCALAPPDATA "Programs/Swift/Runtimes/$version/usr/bin")
        (Join-Path $env:ProgramFiles "Swift/Runtimes/$version/usr/bin")
        (Join-Path $env:ProgramFiles 'Swift/runtime-development/usr/bin')
        $info.paths.runtimeLibraryPaths
        (Split-Path $swift -Parent)
        $env:PATH -split ';' | Where-Object { $_ -match '[\\/]Swift[\\/]' }
        if ($env:VCToolsRedistDir) {
            Get-ChildItem (Join-Path $env:VCToolsRedistDir 'x64') -Directory -ErrorAction SilentlyContinue |
                Where-Object Name -Like 'Microsoft.VC*.CRT' | ForEach-Object FullName
        }
    ) | Where-Object { $_ -and (Test-Path -LiteralPath $_ -PathType Container) } | Select-Object -Unique
    $pending = [Collections.Generic.Queue[string]]::new()
    $visited = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $pending.Enqueue($Executable)
    while ($pending.Count -gt 0) {
        $binary = $pending.Dequeue()
        foreach ($line in (& $dumpbin /nologo /dependents $binary)) {
            if ($line -notmatch '^\s+([\w.+-]+\.dll)\s*$') { continue }
            $name = $Matches[1]
            if (!$visited.Add($name) -or $name -match '^(api-ms-|ext-ms-)') { continue }
            $destinationFile = Join-Path $Destination $name
            $source = $directories | ForEach-Object { Join-Path $_ $name } |
                Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
            if ($source) {
                Copy-Item -LiteralPath $source -Destination $destinationFile -Force
                $pending.Enqueue($destinationFile)
            } elseif (Test-Path -LiteralPath $destinationFile -PathType Leaf) {
                $pending.Enqueue($destinationFile)
            } elseif (!(Test-Path -LiteralPath (Join-Path ([Environment]::SystemDirectory) $name))) {
                throw "Could not find runtime dependency $name."
            }
        }
    }
}
