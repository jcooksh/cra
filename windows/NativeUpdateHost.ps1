function Build-CraNativeUpdateHost([string] $IntermediateDirectory, [string] $Compiler, [string] $VelopackArchive) {
    $archiveName = 'velopack_libc_1.2.161.zip'
    $digest = '31de8f2cf05a47bd5328a9f98b0c41aec1582156f6075f1058b26941f7f17c20'
    if (!$VelopackArchive) {
        $VelopackArchive = Join-Path $IntermediateDirectory $archiveName
        if (!(Test-Path -LiteralPath $VelopackArchive -PathType Leaf) -or
            (Get-FileHash -LiteralPath $VelopackArchive -Algorithm SHA256).Hash -ne $digest) {
            Invoke-WebRequest -Uri "https://github.com/velopack/velopack/releases/download/1.2.161/$archiveName" `
                -OutFile $VelopackArchive -TimeoutSec 120
        }
    }
    if ((Get-FileHash -LiteralPath $VelopackArchive -Algorithm SHA256).Hash -ne $digest) {
        throw 'The Velopack archive did not match the pinned SHA-256.'
    }

    $vendor = Join-Path $IntermediateDirectory 'Velopack'
    $vendorInclude = Join-Path $vendor 'include'
    $library = Join-Path $vendor 'lib/velopack_libc_win_x64_msvc.dll.lib'
    $runtime = Join-Path $vendor 'lib/velopack_libc_win_x64_msvc.dll'
    if (!(Test-Path -LiteralPath (Join-Path $vendorInclude 'Velopack.h') -PathType Leaf) -or
        !(Test-Path -LiteralPath $library -PathType Leaf) -or !(Test-Path -LiteralPath $runtime -PathType Leaf)) {
        Expand-Archive -LiteralPath $VelopackArchive -DestinationPath $vendor -Force
    }

    $native = Join-Path $PSScriptRoot 'Frameworks/Sparkle/UpdateHost'
    $include = Join-Path $native 'include'
    $objects = foreach ($file in Get-ChildItem -LiteralPath $native -File -Filter '*.cpp') {
        $object = Join-Path $IntermediateDirectory ($file.BaseName + '.obj')
        & $Compiler /nologo /c /MD /O2 /EHsc /std:c++17 /utf-8 "/I$include" "/I$vendorInclude" "/Fo$object" $file.FullName | Out-Host
        $object
    }
    [pscustomobject]@{
        Include = $include
        Objects = @($objects)
        Library = $library
        Runtime = $runtime
        License = Join-Path $native 'VELOPACK-LICENSE.txt'
    }
}
