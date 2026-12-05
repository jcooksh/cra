function Build-CraCryptoCompatibility([string] $Compiler, [string] $ScratchDirectory) {
    $package = Join-Path $PSScriptRoot 'CryptoCompatibility'
    $options = @('--force-resolved-versions', '--product', 'CraWindowsCrypto')
    $binaryDirectory = Build-CraSwiftPackage -Compiler $Compiler -Package $package -ScratchDirectory $ScratchDirectory -BuildOptions $options
    $moduleDirectory = @((Join-Path $binaryDirectory 'Modules'), $binaryDirectory) |
        Where-Object { Test-Path -LiteralPath (Join-Path $_ 'Crypto.swiftmodule') } |
        Select-Object -First 1
    if (!$moduleDirectory) { throw "The Swift Crypto module is missing from $binaryDirectory." }
    $moduleDirectory
}
