#requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $TrustedExecutable,
    [Parameter(Mandatory)][string] $OtherTrustedExecutable,
    [string] $OutputDirectory,
    [string] $TranslatorExecutable,
    [string] $TranslatorBuildDirectory
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Set-StrictMode -Version Latest
if (!$IsWindows) { throw 'The code-signing probe requires Windows x64.' }
$repo = Split-Path $PSScriptRoot -Parent
if (!$OutputDirectory) { $OutputDirectory = Join-Path $repo 'build/windows-code-signing-probe' }
$work = Join-Path ([IO.Path]::GetFullPath($OutputDirectory)) 'intermediate'
$app = Join-Path ([IO.Path]::GetFullPath($OutputDirectory)) 'app'
$fixture = Join-Path $app 'fixtures'
$installed = Join-Path $fixture 'installed'
$unexpected = Join-Path $fixture 'unexpected'
$null = New-Item -ItemType Directory -Path $work, $installed, $unexpected -Force

if (!(Get-Command cl.exe -ErrorAction SilentlyContinue) -or !(Get-Command signtool.exe -ErrorAction SilentlyContinue)) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio/Installer/vswhere.exe'
    if (!(Test-Path -LiteralPath $vswhere)) { throw 'Visual Studio x64 C++ build tools and a Windows SDK are required.' }
    $vs = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath |
        Select-Object -First 1
    if (!$vs) { throw 'Visual Studio x64 C++ build tools are required.' }
    Import-Module (Join-Path $vs 'Common7/Tools/Microsoft.VisualStudio.DevShell.dll')
    Enter-VsDevShell -VsInstallPath $vs -SkipAutomaticLocation -DevCmdArguments '-arch=x64 -host_arch=x64' | Out-Null
}

. (Join-Path $PSScriptRoot 'SwiftToolchain.ps1')
. (Join-Path $PSScriptRoot 'SecurityCompatibility.ps1')
$swift = Find-CraSwiftCompiler
if (!$TranslatorExecutable) {
    if (!$TranslatorBuildDirectory) { $TranslatorBuildDirectory = Join-Path $work 'translator' }
    $TranslatorExecutable = Build-CraTranslator $swift (Join-Path $PSScriptRoot 'Translator') $TranslatorBuildDirectory
}
$generated = Join-Path $work 'NewestCopy.windows.swift'
& $TranslatorExecutable --extract-newest-copy-signing (Join-Path $repo 'Sources/Cra/App/NewestCopy.swift') $generated

$common = @('-target', 'x86_64-unknown-windows-msvc', '-swift-version', '5',
    '-I', $work, '-I', (Join-Path $PSScriptRoot 'Frameworks/Security/Native'),
    '-module-cache-path', (Join-Path $work 'module-cache'))
$objects = Build-CraSecurityCompatibility -Compiler $swift -CompilerFlags $common -IntermediateDirectory $work
$executable = Join-Path $app 'CodeSigningCompatibilityChecks.exe'
& $swift @common -parse-as-library -whole-module-optimization -emit-executable -o $executable `
    $generated (Join-Path $PSScriptRoot 'Tests/CodeSigningCompatibility/main.swift') @objects
Copy-CraSwiftRuntime $swift $executable $app

Copy-Item -LiteralPath $TrustedExecutable -Destination (Join-Path $installed 'Cra.exe') -Force
Copy-Item -LiteralPath $TrustedExecutable -Destination (Join-Path $unexpected 'unrelated.exe') -Force
Copy-Item -LiteralPath $OtherTrustedExecutable -Destination (Join-Path $fixture 'other.exe') -Force
@($TrustedExecutable, $OtherTrustedExecutable) | ForEach-Object {
    $signature = Get-AuthenticodeSignature -LiteralPath $_
    if ($signature.Status -ne 'Valid' -or $signature.SignatureType -ne 'Authenticode') {
        throw "Expected an executable with a trusted embedded signature: $_"
    }
    'authenticode-sha256:' + $signature.SignerCertificate.GetCertHashString(
        [Security.Cryptography.HashAlgorithmName]::SHA256).ToLowerInvariant()
} | Set-Content -LiteralPath (Join-Path $fixture 'expected-signers.txt') -Encoding utf8

$untrusted = Join-Path $fixture 'untrusted.exe'
$ambiguous = Join-Path $fixture 'ambiguous.exe'
Copy-Item -LiteralPath $executable -Destination $untrusted -Force
Copy-Item -LiteralPath $TrustedExecutable -Destination $ambiguous -Force
# Sign fixture copies with an isolated test key exported directly to a
# temporary PFX. The certificate is never added to a Windows store.
$key = [Security.Cryptography.RSA]::Create(2048)
$password = [Guid]::NewGuid().ToString('N')
$pfx = Join-Path $work "signer-$([Guid]::NewGuid().ToString('N')).pfx"
try {
    $request = [Security.Cryptography.X509Certificates.CertificateRequest]::new(
        'CN=Cra untrusted test signer', $key, [Security.Cryptography.HashAlgorithmName]::SHA256,
        [Security.Cryptography.RSASignaturePadding]::Pkcs1)
    $usages = [Security.Cryptography.OidCollection]::new()
    $null = $usages.Add([Security.Cryptography.Oid]::new('1.3.6.1.5.5.7.3.3'))
    $request.CertificateExtensions.Add([Security.Cryptography.X509Certificates.X509EnhancedKeyUsageExtension]::new($usages, $true))
    $certificate = $request.CreateSelfSigned([DateTimeOffset]::UtcNow.AddHours(-1), [DateTimeOffset]::UtcNow.AddDays(1))
    try {
        [IO.File]::WriteAllBytes($pfx, $certificate.Export([Security.Cryptography.X509Certificates.X509ContentType]::Pfx, $password))
        & signtool.exe sign /q /fd SHA256 /f $pfx /p $password $untrusted
        & signtool.exe sign /q /as /fd SHA256 /f $pfx /p $password $ambiguous
    } finally { $certificate.Dispose() }
} finally {
    $key.Dispose()
    if (Test-Path -LiteralPath $pfx) { Remove-Item -LiteralPath $pfx }
}
Write-Host "Built original-source code-signing checks in $app."
