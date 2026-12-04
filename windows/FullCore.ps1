# Compile the same CraCore package that the Mac app imports. Generate the
# supported Objective-C and Foundation adaptations at their original locations.
function Build-CraCompleteCore {
    param(
        [string] $Compiler,
        [string[]] $CompilerFlags,
        [string] $PackageDirectory,
        [string[]] $PlatformSources,
        [string] $IntermediateDirectory,
        [string] $Translator
    )
    $sourceDirectory = Join-Path $PackageDirectory 'Sources/CraCore'
    $originals = @(Get-ChildItem $sourceDirectory -Recurse -Filter '*.swift' -File | Sort-Object FullName)
    $adapted = @{}
    foreach ($name in 'ArcThemeImport', 'ChromiumLocale', 'CommandBarScore', 'SettingsMerge') {
        $source = (Get-Item -LiteralPath (Join-Path $sourceDirectory "$name.swift")).FullName
        $generated = Join-Path $IntermediateDirectory "$name.windows.swift"
        & $Translator $source $generated | Out-Host
        $adapted[$source] = $generated
    }
    $files = @($originals | ForEach-Object {
        if ($adapted.ContainsKey($_.FullName)) { $adapted[$_.FullName] } else { $_.FullName }
    })
    $list = Join-Path $IntermediateDirectory 'full-core-inputs.rsp'
    ($files + $PlatformSources) | ForEach-Object { '"{0}"' -f ($_.Replace('\','/')) } | Set-Content -LiteralPath $list -Encoding utf8
    $module = Join-Path $IntermediateDirectory 'CraCore.swiftmodule'
    $object = Join-Path $IntermediateDirectory 'CraCore.obj'
    $library = Join-Path $IntermediateDirectory 'CraCore.lib'
    Write-Host "Building the complete CraCore Windows library from $($originals.Count) upstream files."
    & $Compiler @CompilerFlags -enable-testing -parse-as-library -whole-module-optimization -static -emit-object -emit-module -module-name CraCore -emit-module-path $module -o $object "@$list" | Out-Host
    & lib.exe /nologo "/out:$library" $object | Out-Host
    $library
}
