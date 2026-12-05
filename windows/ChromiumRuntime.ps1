function Get-CraChromiumAssemblyManifest([string] $HostExecutable) {
    $hostFile = Get-Item -LiteralPath $HostExecutable -ErrorAction Stop
    $version = $hostFile.VersionInfo.FileVersionRaw.ToString(4)
    $manifest = Join-Path $hostFile.DirectoryName "$version.manifest"
    if (!(Test-Path -LiteralPath $manifest -PathType Leaf)) {
        throw "The Chromium host requires its private assembly manifest $version.manifest."
    }
    $xml = [xml](Get-Content -Raw -LiteralPath $manifest)
    $assembly = $xml.DocumentElement
    $identity = $assembly.assemblyIdentity
    if ($assembly.NamespaceURI -cne 'urn:schemas-microsoft-com:asm.v1' -or
        $identity.name -cne $version -or $identity.version -cne $version -or
        $identity.type -cne 'win32' -or @($assembly.file.name) -notcontains 'chrome_elf.dll') {
        throw "The Chromium assembly manifest does not match $($hostFile.Name) version $version."
    }
    $manifest
}
