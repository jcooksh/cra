function Get-CraOriginalSwiftSources {
    param([string] $Checkout, [string] $Revision, [string] $Directory)

    $tree = @(git -C $Checkout -c core.quotePath=false ls-tree -r $Revision -- $Directory)
    if ($LASTEXITCODE -ne 0) { throw "Could not read upstream Swift sources in $Directory." }
    $paths = @()
    $expected = @()
    foreach ($entry in $tree) {
        if ($entry -match '^100(?:644|755) blob ([a-f0-9]+)\t(.+\.swift)$') {
            $expected += $Matches[1]
            $paths += $Matches[2]
        }
    }
    if (!$paths.Count) { throw "No tracked Swift sources in $Directory at $Revision." }

    $actual = @($paths | git -C $Checkout hash-object --no-filters --stdin-paths)
    if ($LASTEXITCODE -ne 0 -or $actual.Count -ne $paths.Count) {
        throw "Could not read all original Swift files from $Checkout."
    }
    for ($i = 0; $i -lt $paths.Count; $i++) {
        if ($actual[$i] -cne $expected[$i]) {
            throw "Swift file differs from upstream Git blob: $($paths[$i]). Check out the release with its original line endings."
        }
    }
    Write-Host "Verified $($paths.Count) original Swift files in $Directory at $Revision."
    $paths | ForEach-Object { Join-Path $Checkout $_ }
}

# Compile CraCore with the Windows Foundation support files. The legacy build
# still uses generated adaptations where the Windows SDK lacks upstream APIs.
function Build-CraCompleteCore {
    param(
        [string] $Compiler,
        [string[]] $CompilerFlags,
        [string] $PackageDirectory,
        [string[]] $PlatformSources,
        [string] $IntermediateDirectory,
        [string] $Translator,
        [string[]] $OriginalInputs,
        [string] $OriginalSettingsMerge
    )
    if ($OriginalInputs) {
        $files = $OriginalInputs
    } else {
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
    }
    $list = Join-Path $IntermediateDirectory 'full-core-inputs.rsp'
    ($files + $PlatformSources) | ForEach-Object { '"{0}"' -f ($_.Replace('\','/')) } | Set-Content -LiteralPath $list -Encoding utf8
    $module = Join-Path $IntermediateDirectory 'CraCore.swiftmodule'
    $object = Join-Path $IntermediateDirectory 'CraCore.obj'
    $library = Join-Path $IntermediateDirectory 'CraCore.lib'
    Write-Host "Building the complete CraCore Windows library from $($files.Count) upstream files."
    $base = $list
    $options = @()
    if ($OriginalSettingsMerge) {
        $base = Join-Path $IntermediateDirectory 'full-core-base-inputs.rsp'
        @($files | Where-Object { $_ -ne $OriginalSettingsMerge }) + $PlatformSources |
            ForEach-Object { '"{0}"' -f ($_.Replace('\','/')) } | Set-Content -LiteralPath $base -Encoding utf8
        $options += '-no-emit-module-separately-wmo'
    }
    & $Compiler @CompilerFlags @options -enable-testing -parse-as-library -whole-module-optimization -static -emit-object -emit-module -module-name CraCore -emit-module-path $module -o $object "@$base" | Out-Host
    $objects = @($object)
    if ($OriginalSettingsMerge) {
        Write-Host 'Compiling the original SettingsMerge.swift with the Windows Foundation bridge.'
        . (Join-Path $PSScriptRoot 'StrictSettingsMerge.ps1')
        $objects += Build-CraOriginalSettingsMerge -Compiler $Compiler -CompilerFlags $CompilerFlags -IntermediateDirectory $IntermediateDirectory -OriginalSource $OriginalSettingsMerge
    }
    & lib.exe /nologo "/out:$library" @objects | Out-Host
    $library
}
