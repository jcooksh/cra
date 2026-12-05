function Build-CraCryptoCompatibility([string] $Compiler, [string] $ScratchDirectory) {
    $driver = Join-Path (Split-Path $Compiler -Parent) 'swift-build.exe'
    if (!(Test-Path -LiteralPath $driver -PathType Leaf)) {
        $driver = (Get-Command swift-build.exe -ErrorAction Stop).Source
    }
    $compilerVersion = [regex]::Match((& $Compiler --version | Out-String), 'Swift version (\d+\.\d+\.\d+)').Groups[1].Value
    $builderVersion = [regex]::Match((& $driver --version | Out-String), 'Swift (\d+\.\d+\.\d+)').Groups[1].Value
    if (!$compilerVersion -or $builderVersion -ne $compilerVersion) {
        throw "Swift Package Manager $builderVersion must match Swift $compilerVersion."
    }
    $package = Join-Path $PSScriptRoot 'CryptoCompatibility'
    $arguments = @('--package-path', $package, '--scratch-path', $ScratchDirectory)
    $previousCompiler = $env:SWIFT_EXEC
    try {
        $env:SWIFT_EXEC = $Compiler
        & $driver @arguments --jobs 4 --force-resolved-versions --product CraWindowsCrypto | Out-Host
        if ($LASTEXITCODE -ne 0) { throw 'The pinned Windows Swift Crypto package failed to build.' }
        $binaryDirectory = (& $driver @arguments --show-bin-path | Select-Object -Last 1).Trim()
        if ($LASTEXITCODE -ne 0) { throw 'SwiftPM could not locate the Windows Swift Crypto build.' }
    } finally {
        $env:SWIFT_EXEC = $previousCompiler
    }
    $moduleDirectory = @((Join-Path $binaryDirectory 'Modules'), $binaryDirectory) |
        Where-Object { Test-Path -LiteralPath (Join-Path $_ 'Crypto.swiftmodule') } |
        Select-Object -First 1
    if (!$moduleDirectory) { throw "The Swift Crypto module is missing from $binaryDirectory." }
    $moduleDirectory
}
