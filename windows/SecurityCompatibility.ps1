function Build-CraSecurityCompatibility {
    param(
        [string] $Compiler,
        [string[]] $CompilerFlags,
        [string] $IntermediateDirectory
    )

    $framework = Join-Path $PSScriptRoot 'Frameworks/Security'
    $native = Join-Path $framework 'Native'
    $nativeObject = Join-Path $IntermediateDirectory 'Authenticode.obj'
    $swiftObject = Join-Path $IntermediateDirectory 'Security.obj'
    & cl.exe /nologo /c /MD /O2 /std:c17 /utf-8 "/Fo$nativeObject" (Join-Path $native 'Authenticode.c') | Out-Host
    & $Compiler @CompilerFlags -I $native -parse-as-library -static -emit-object -emit-module -module-name Security `
        -emit-module-path (Join-Path $IntermediateDirectory 'Security.swiftmodule') -o $swiftObject `
        (Join-Path $framework 'CodeSigning.swift') | Out-Host
    $nativeObject, $swiftObject
}
