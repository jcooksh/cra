function Get-CraReleaseBaseURL {
    param([Parameter(Mandatory)][string] $BaseURL)

    $uri = [uri] $BaseURL
    if (!$uri.IsAbsoluteUri -or $uri.Scheme -ne 'https' -or !$uri.Host -or $uri.UserInfo -or $uri.Query -or $uri.Fragment) {
        throw 'The Windows update feed must use an HTTPS directory without credentials, a query, or a fragment.'
    }
    return $uri.AbsoluteUri.TrimEnd('/') + '/'
}

function Write-CraUpdateConfiguration {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][string] $Path,
        [string] $ReleaseBaseURL,
        [string] $ReleasePackageID,
        [string] $ReleasePublicKey,
        [ValidatePattern('^[A-Za-z0-9._-]+$')][string] $ReleaseChannel = 'win-x64'
    )

    if ($ReleaseBaseURL -or $ReleasePackageID -or $ReleasePublicKey) {
        if (!$ReleaseBaseURL -or $ReleasePackageID -notmatch '^[A-Za-z0-9.]+$' -or
            $ReleasePublicKey -notmatch '^[A-Za-z0-9+/]+={0,2}$') {
            throw 'An HTTPS release directory, package ID, and base64 public key are required together.'
        }
        $ReleaseBaseURL = Get-CraReleaseBaseURL $ReleaseBaseURL
        $key = [Convert]::FromBase64String($ReleasePublicKey)
        $verifier = [Security.Cryptography.ECDsa]::Create()
        try {
            $length = 0
            $verifier.ImportSubjectPublicKeyInfo($key, [ref] $length)
            if ($length -ne $key.Length -or $verifier.ExportParameters($false).Curve.Oid.Value -ne '1.2.840.10045.3.1.7') {
                throw 'The Windows update key must be one DER SubjectPublicKeyInfo for P-256.'
            }
        } finally {
            $verifier.Dispose()
        }
    }

    @"
enum WindowsUpdateBuildConfiguration {
    static let baseURL = $(ConvertTo-Json -InputObject ([string] $ReleaseBaseURL) -Compress)
    static let packageID = $(ConvertTo-Json -InputObject ([string] $ReleasePackageID) -Compress)
    static let publicKey = $(ConvertTo-Json -InputObject ([string] $ReleasePublicKey) -Compress)
    static let channel = "$ReleaseChannel"
}
"@ | Set-Content -LiteralPath $Path -Encoding utf8
}
