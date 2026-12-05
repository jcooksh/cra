function Build-CraCryptoCompatibility([string] $Compiler, [string] $ScratchDirectory) {
    $package = Join-Path $PSScriptRoot 'CryptoCompatibility'
    $options = @('--force-resolved-versions', '--product', 'CraWindowsCrypto')
    $binaryDirectory = Build-CraSwiftPackage -Compiler $Compiler -Package $package -ScratchDirectory $ScratchDirectory -BuildOptions $options
    $moduleDirectory = @((Join-Path $binaryDirectory 'Modules'), $binaryDirectory) |
        Where-Object { Test-Path -LiteralPath (Join-Path $_ 'Crypto.swiftmodule') } |
        Select-Object -First 1
    if (!$moduleDirectory) { throw "The Swift Crypto module is missing from $binaryDirectory." }
    $library = @('CraWindowsCrypto.lib', 'libCraWindowsCrypto.lib', 'libCraWindowsCrypto.a') |
        ForEach-Object { Join-Path $binaryDirectory $_ } |
        Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | Select-Object -First 1
    if (!$library) { throw "The static CraWindowsCrypto library is missing from $binaryDirectory." }
    [pscustomobject]@{ ModuleDirectory = $moduleDirectory; Library = $library }
}
