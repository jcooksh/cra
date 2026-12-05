function Get-CraLZ4Source([string] $IntermediateDirectory) {
    $package = 'lz4-1.11.1'
    $archive = Join-Path $IntermediateDirectory "$package.tar.gz"
    $sha256 = '683FED08A844AD012196381E40BADF80C0BBE4962959761416D41C9E67D77EC7'
    if (!(Test-Path -LiteralPath $archive) -or (Get-FileHash -LiteralPath $archive).Hash -ne $sha256) {
        $download = Join-Path $IntermediateDirectory "lz4-$([guid]::NewGuid()).tar.gz"
        try {
            Invoke-WebRequest -Uri 'https://codeload.github.com/lz4/lz4/tar.gz/refs/tags/v1.11.1' -OutFile $download -TimeoutSec 60
            if ((Get-FileHash -LiteralPath $download).Hash -ne $sha256) {
                throw 'The downloaded LZ4 source did not match its pinned SHA-256.'
            }
            Move-Item -LiteralPath $download -Destination $archive -Force
        } finally {
            if (Test-Path -LiteralPath $download) { Remove-Item -LiteralPath $download -Force }
        }
    }

    tar.exe -xzf $archive -C $IntermediateDirectory "$package/lib/lz4.c" "$package/lib/lz4.h" "$package/lib/LICENSE"
    Join-Path $IntermediateDirectory "$package/lib"
}
