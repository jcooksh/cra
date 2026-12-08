function Build-CraOriginalSettingsMerge {
    param(
        [Parameter(Mandatory)][string] $Compiler,
        [Parameter(Mandatory)][string[]] $CompilerFlags,
        [Parameter(Mandatory)][string] $IntermediateDirectory,
        [Parameter(Mandatory)][string] $OriginalSource
    )

    $bridge = Join-Path $PSScriptRoot 'Frameworks/SettingsMergeSupport'
    $foundation = Join-Path $IntermediateDirectory 'CraSettingsFoundation.obj'
    $merge = Join-Path $IntermediateDirectory 'CraCoreSettingsMerge.obj'
    $scoped = Join-Path $IntermediateDirectory 'CraCoreSettingsMerge.scoped.obj'
    $dispatch = Join-Path $IntermediateDirectory 'CraSettingsDispatch.obj'
    $options = @('-parse-as-library', '-static', '-whole-module-optimization', '-no-emit-module-separately-wmo', '-emit-object', '-emit-module')
    $foundationOutput = Join-Path $IntermediateDirectory 'CraSettingsFoundation.swiftmodule'
    $mergeOutput = Join-Path $IntermediateDirectory 'CraCoreSettingsMerge.swiftmodule'
    $foundationSource = Join-Path $bridge 'FoundationBridge.swift'
    $aliasesSource = Join-Path $bridge 'JSONAliases.swift'
    $headers = Join-Path $bridge 'ObjC'
    & $Compiler @CompilerFlags @options -module-name CraSettingsFoundation -emit-module-path $foundationOutput -o $foundation $foundationSource | Out-Host
    $interop = @('-Xfrontend', '-enable-objc-interop', '-Xfrontend', '-disable-autolink-library', '-Xfrontend', 'objc',
        '-Xfrontend', '-import-module', '-Xfrontend', 'CraCore', '-Xfrontend', '-import-module', '-Xfrontend', 'CraSettingsObject')
    & $Compiler @CompilerFlags @options @interop -I $headers -module-name CraCoreSettingsMerge -emit-module-path $mergeOutput -o $merge $aliasesSource $OriginalSource | Out-Host

    $toolchain = Split-Path $Compiler -Parent
    $nm = Join-Path $toolchain 'llvm-nm.exe'
    $objcopy = Join-Path $toolchain 'llvm-objcopy.exe'
    if (!(Test-Path -LiteralPath $nm -PathType Leaf)) { $nm = (Get-Command llvm-nm.exe -ErrorAction Stop).Source }
    if (!(Test-Path -LiteralPath $objcopy -PathType Leaf)) { $objcopy = (Get-Command llvm-objcopy.exe -ErrorAction Stop).Source }
    $imports = @(& $nm --undefined-only $merge | ForEach-Object {
        if ($_ -match '\bU\s+((?:__imp_)?(?:objc_|swift_unknownObject|OBJC_)\S+)$') { $Matches[1] }
    } | Sort-Object -Unique)
    if ($imports.Count -ne 2 -or (Compare-Object @('__imp_objc_msgSend', '__imp_swift_unknownObjectRelease') $imports)) {
        throw "SettingsMerge emitted unexpected Objective-C imports: $($imports -join ', ')."
    }
    $remap = @('--redefine-sym=__imp_objc_msgSend=__imp_craSettingsIsEqual',
        '--redefine-sym=__imp_swift_unknownObjectRelease=__imp_craSettingsRelease')
    & $objcopy @remap $merge $scoped | Out-Host
    & cl.exe /nologo /c /MD /std:c17 /utf-8 /W4 /WX "/Fo$dispatch" (Join-Path $bridge 'Dispatch.c') | Out-Host
    $foundation, $scoped, $dispatch
}
