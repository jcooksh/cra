function Build-CraDisplayProjection {
    param(
        [string] $Compiler,
        [string[]] $CompilerFlags,
        [string] $IntermediateDirectory,
        [string] $CacheDirectory
    )
    $work = Join-Path $IntermediateDirectory 'display-projection'
    if (!$CacheDirectory) { $CacheDirectory = Join-Path $work 'packages' }
    $null = New-Item -ItemType Directory -Path $work, $CacheDirectory -Force
    $inputs = @(
        @{
            ID = 'thebrowsercompany.swiftwinrt'
            Version = '0.6.0'
            SHA256 = '7262333b4a1dcf5d6ad0f4ed14736eaa860bab99daf8ed9e35ddce63b21b679f'
        }
        @{
            ID = 'microsoft.windows.sdk.contracts'
            Version = '10.0.26100.1'
            SHA256 = '933d0aee3bf2ec5ad04d2e19d27609a95eecec4d3ff0f50b222e2e3931819ef9'
        }
    )
    foreach ($package in $inputs) {
        $name = "$($package.ID).$($package.Version).nupkg"
        $archive = Join-Path $CacheDirectory $name
        if (!(Test-Path -LiteralPath $archive -PathType Leaf)) {
            $temporary = Join-Path $CacheDirectory "$([guid]::NewGuid()).nupkg"
            try {
                $endpoint = "https://api.nuget.org/v3-flatcontainer/$($package.ID)/$($package.Version)/$name"
                Invoke-WebRequest -Uri $endpoint -OutFile $temporary -TimeoutSec 120
                if ((Get-FileHash -LiteralPath $temporary).Hash -ne $package.SHA256) {
                    throw "Unexpected SHA-256 for $name."
                }
                Move-Item -LiteralPath $temporary -Destination $archive -Force
            } finally {
                if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary }
            }
        }
        if ((Get-FileHash -LiteralPath $archive).Hash -ne $package.SHA256) {
            throw "Unexpected SHA-256 for $archive."
        }
        [IO.Compression.ZipFile]::ExtractToDirectory($archive, (Join-Path $work $package.ID), $true)
    }

    $generator = Join-Path $work 'thebrowsercompany.swiftwinrt/bin/swiftwinrt.exe'
    $metadata = Join-Path $work 'microsoft.windows.sdk.contracts/ref/netstandard2.0'
    $generated = Join-Path $work 'generated'
    $response = Join-Path $work 'swiftwinrt.rsp'
    @(
        ('-output "{0}"' -f $generated)
        '-include Windows.UI.ViewManagement.UISettings'
        '-include Windows.Security.Authorization.AppCapabilityAccess.AppCapability'
        # The generator's bundled Swift support refers to Foundation collections and property values.
        '-include Windows.Foundation'
        '-include Windows.Foundation.Collections'
        # PropertyValue is supplied by the bundled support. GuidHelper is unused.
        '-exclude Windows.Foundation.PropertyValue'
        '-exclude Windows.Foundation.GuidHelper'
        '-exclude Windows.Foundation.IGuidHelperStatics'
        # The complete SDK contract set resolves cross-contract type references.
        Get-ChildItem -LiteralPath $metadata -Filter '*.winmd' -File | Sort-Object Name |
            ForEach-Object { '-input "{0}"' -f $_.FullName }
    ) | Set-Content -LiteralPath $response -Encoding utf8NoBOM
    & $generator "@$response" | Out-Host

    $source = Join-Path $generated 'Sources'
    $include = Join-Path $source 'CWinRT/include'
    $objects = foreach ($module in 'WindowsFoundation', 'UWP') {
        $files = @(Get-ChildItem -LiteralPath (Join-Path $source $module) -Filter '*.swift' -File -Recurse |
            Sort-Object FullName | ForEach-Object FullName)
        $object = Join-Path $IntermediateDirectory "$module.obj"
        $emit = @('-emit-object', '-emit-module', '-module-name', $module,
            '-emit-module-path', (Join-Path $IntermediateDirectory "$module.swiftmodule"), '-o', $object)
        & $Compiler @CompilerFlags -I $include -parse-as-library -static -whole-module-optimization @emit @files | Out-Host
        $object
    }
    @{ Include = $include; Objects = $objects }
}
