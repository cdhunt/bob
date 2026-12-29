# Loads bob and bob.builder from source, so that this project can build itself. Other projects install bob.builder
# from the PowerShell Gallery. Both modules are copied, because the source has no manifests and does not load its functions.
$ErrorActionPreference = 'Stop'

$sources = [ordered]@{ 'bob' = "$PSScriptRoot/src"; 'bob.builder' = "$PSScriptRoot/builder/src" }
foreach ($name in $sources.Keys) {
    $target = "$PSScriptRoot/.bootstrap/$name"
    if (Test-Path $target) { Remove-Item $target -Recurse -Force }
    $null = New-Item $target -ItemType Directory
    Copy-Item "$($sources[$name])/*" $target -Recurse

    foreach ($file in Get-ChildItem "$target/public/*.ps1", "$target/private/*.ps1") {
        '. "$PSScriptRoot/{0}/{1}"' -f $file.Directory.Name, $file.Name | Add-Content "$target/$name.psm1"
    }
    $manifest = @{ RootModule = "$name.psm1"; FunctionsToExport = (Get-ChildItem "$target/public/*.ps1").BaseName }
    if (Test-Path "$target/$name.format.ps1xml") { $manifest.FormatsToProcess = "$name.format.ps1xml" }
    New-ModuleManifest "$target/$name.psd1" @manifest
    Import-Module "$target/$name.psd1" -Force -Global
}
