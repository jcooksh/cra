param([Parameter(Mandatory)][string] $OutputDirectory)
$ErrorActionPreference='Stop'
$path=New-Item -ItemType Directory -Path $OutputDirectory
$pkcs=[Security.Cryptography.RSASignaturePadding]::Pkcs1
$sha=[Security.Cryptography.HashAlgorithmName]::SHA256
$now=[DateTimeOffset]::UtcNow
$issuerKey=[Security.Cryptography.RSA]::Create(2048)
$leafKey=[Security.Cryptography.RSA]::Create(2048)
try {
    $issuerName='CN=Cra disposable upgrade fixture '+[guid]::NewGuid().ToString('N')
    $caRequest=[Security.Cryptography.X509Certificates.CertificateRequest]::new($issuerName, $issuerKey, $sha, $pkcs)
    $caRequest.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new($true,$true,0,$true))
    $caRequest.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509KeyUsageExtension]::new([Security.Cryptography.X509Certificates.X509KeyUsageFlags]::KeyCertSign,$true))
    $ca=$caRequest.CreateSelfSigned($now.AddMinutes(-5), $now.AddHours(4))
    try {
        $request=[Security.Cryptography.X509Certificates.CertificateRequest]::new('CN=localhost', $leafKey, $sha, $pkcs)
        $san=[Security.Cryptography.X509Certificates.SubjectAlternativeNameBuilder]::new()
        $san.AddIpAddress([Net.IPAddress]::Loopback)
        $san.AddDnsName('localhost')
        $request.CertificateExtensions.Add($san.Build())
        $usage=[Security.Cryptography.OidCollection]::new()
        $null=$usage.Add([Security.Cryptography.Oid]::new('1.3.6.1.5.5.7.3.1'))
        $request.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]::new($usage,$true))
        $request.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509BasicConstraintsExtension]::new($false,$false,0,$true))
        $server=$request.Create($ca, $now.AddMinutes(-5), $now.AddHours(2), [Security.Cryptography.RandomNumberGenerator]::GetBytes(16))
        try {
            [IO.File]::WriteAllBytes((Join-Path $path.FullName 'test-root.cer'), $ca.RawData)
            Set-Content -LiteralPath (Join-Path $path.FullName 'server.pem') -Value $server.ExportCertificatePem() -Encoding ascii
            Set-Content -LiteralPath (Join-Path $path.FullName 'server-key.pem') -Value $leafKey.ExportPkcs8PrivateKeyPem() -Encoding ascii
        } finally { $server.Dispose() }
    } finally { $ca.Dispose() }
} finally {
    $leafKey.Dispose()
    $issuerKey.Dispose()
}
