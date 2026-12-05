function Write-CraSignedReleaseFeed {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $Directory,
        [Parameter(Mandatory)][string] $PackageID,
        [Parameter(Mandatory)][string] $Version,
        [Parameter(Mandatory)][string] $Channel,
        [Parameter(Mandatory)][string] $PublicKey,
        [hashtable] $Release
    )

    $feedPath = Join-Path $Directory "releases.$Channel.json"
    $feed = Get-Content -LiteralPath $feedPath -Raw | ConvertFrom-Json -AsHashtable
    $assets = @($feed.Assets)
    if ($assets.Count -ne 1) { throw 'Expected one full package from this release build.' }
    $asset = $assets[0]
    if ($asset.Type -cne 'Full' -or $asset.PackageId -ine $PackageID -or $asset.Version -cne $Version -or
        $asset.FileName -cnotmatch '\A[A-Za-z0-9._-]{1,234}\.nupkg\z' -or
        $asset.SHA256 -notmatch '\A[0-9a-f]{64}\z') {
        throw 'Velopack did not produce the expected full package metadata.'
    }
    $package = Get-Item -LiteralPath (Join-Path $Directory $asset.FileName)
    if ($package.PSIsContainer -or $package.Length -le 0 -or $package.Length -ne $asset.Size -or
        (Get-FileHash -LiteralPath $package.FullName -Algorithm SHA256).Hash -ine $asset.SHA256) {
        throw 'The Windows package does not match the release metadata.'
    }

    if (!$env:CRA_WINDOWS_FEED_PRIVATE_KEY) { throw 'Set CRA_WINDOWS_FEED_PRIVATE_KEY to the base64 PKCS#8 signing key.' }
    $key = [Convert]::FromBase64String($env:CRA_WINDOWS_FEED_PRIVATE_KEY)
    $signer = [Security.Cryptography.ECDsa]::Create()
    try {
        $consumed = 0
        $signer.ImportPkcs8PrivateKey($key, [ref] $consumed)
        if ($consumed -ne $key.Length -or
            $signer.ExportParameters($false).Curve.Oid.Value -ne '1.2.840.10045.3.1.7' -or
            [Convert]::ToBase64String($signer.ExportSubjectPublicKeyInfo()) -cne $PublicKey) {
            throw 'The signing key must be P-256 and match the public key embedded in Cra.'
        }

        $content = @{ channel = $Channel; feed = $feed }
        if ($Release) { $content.release = $Release }
        $payload = [Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $content -Depth 10 -Compress))
        $signature = $signer.SignData($payload, [Security.Cryptography.HashAlgorithmName]::SHA256,
            [Security.Cryptography.DSASignatureFormat]::Rfc3279DerSequence)
        $envelope = ConvertTo-Json -InputObject @{
            payload = [Convert]::ToBase64String($payload)
            signature = [Convert]::ToBase64String($signature)
        } -Compress
        if ([Text.Encoding]::UTF8.GetByteCount($envelope) -gt 1MB) { throw 'The signed feed exceeds the updater limit.' }
        Set-Content -LiteralPath (Join-Path $Directory "Cra-updates-$Channel.json") -Value $envelope -Encoding utf8NoBOM -NoNewline
        $package.FullName
    } finally {
        [Array]::Clear($key, 0, $key.Length)
        $signer.Dispose()
    }
}
