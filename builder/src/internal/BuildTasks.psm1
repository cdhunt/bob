# The commands of the standard tasks. A task imports this module into its runspace, so $ProjectRoot, Import-TaskItem and
# Export-TaskItem are available, and the current location is the directory of the task.

function Get-BuildVersion {
    param ([hashtable]$Build)

    $version = $Build.Version
    # nbgv counts commits, so it fails outside a git repository
    $repository = $ProjectRoot
    while ($repository -and !(Test-Path -LiteralPath (Join-Path $repository '.git'))) { $repository = Split-Path $repository }
    if (!$version -and $repository -and (Get-Command nbgv -CommandType Application -ErrorAction Ignore)) {
        $nbgv = nbgv get-version --project $ProjectRoot --format json | ConvertFrom-Json
        $version = [version]::new($nbgv.VersionMajor, $nbgv.VersionMinor, $nbgv.BuildNumber, $nbgv.VersionRevision)
    }
    $file = Join-Path $ProjectRoot 'version.json'
    if (!$version -and (Test-Path -LiteralPath $file)) {
        # Without nbgv, the number of commits is unknown
        if ((Get-Content -LiteralPath $file -Raw | ConvertFrom-Json).version -match '^\d+\.\d+(\.\d+){0,2}') { $version = [version]$Matches[0] }
    }
    $version ??= [version]'0.0.0.0'

    # The missing parts of a version such as 1.0 are -1
    $parts = $version.Major, $version.Minor, [Math]::Max($version.Build, 0), [Math]::Max($version.Revision, 0)
    $short = $parts[0..2] -join '.'
    [pscustomobject]@{
        Major          = $parts[0]
        Minor          = $parts[1]
        Build          = $parts[2]
        Revision       = $parts[3]
        Prerelease     = $Build.Prerelease
        # The PowerShell Gallery accepts a prerelease label only with a version of three parts
        ModuleVersion  = [version]($Build.Prerelease ? $short : ($parts -join '.'))
        PackageVersion = $Build.Prerelease ? "$short-$($Build.Prerelease)" : $short
    }
}

# Returns the section for a version. A section for 1.0 covers every 1.0.x release that has no section of its own.
function Get-ReleaseNote {
    param (
        [string]$Path,
        [pscustomobject]$Version
    )

    if (!$Path) { return }
    if (!$Version.Major -and !$Version.Minor) {
        Write-Host 'A 0.0 build has no release notes'
        return
    }

    $sections = @{}
    $name = $null
    foreach ($line in Get-Content -LiteralPath (Join-Path $ProjectRoot $Path)) {
        if ($line -match '^## ') {
            $name = $line -match '^## \[?v?(\d+(\.\d+)+)\b' ? $Matches[1] : $null
            if ($name) { $sections[$name] = [System.Collections.Generic.List[string]]::new() }
        }
        elseif ($name) { $sections[$name].Add($line) }
    }

    $short = "$($Version.Major).$($Version.Minor)"
    foreach ($candidate in "$short.$($Version.Build)", $short) {
        $notes = ($sections[$candidate] -join "`n").Trim()
        if ($notes) { return $notes }
    }
    throw "$Path needs a section '## $short' or '## $short.$($Version.Build)'. It becomes the release notes."
}

# Copies a file or directory of the project to the same relative path below Destination, without build output of .NET.
function Copy-ProjectItem {
    param (
        [string]$Path,
        [string]$Destination
    )

    $source = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($ProjectRoot, $Path))
    $item = Get-Item -LiteralPath $source -Force
    $files = $item.PSIsContainer ? (Get-ChildItem -LiteralPath $source -Recurse -File -Force) : $item
    foreach ($file in $files) {
        $relative = [System.IO.Path]::GetRelativePath($ProjectRoot, $file.FullName)
        if ($relative.StartsWith('..')) { throw "'$Path' is outside the project." }
        if (($relative -split '[\\/]') -contains 'obj' -or ($relative -split '[\\/]') -contains 'bin') { continue }
        $target = [System.IO.Path]::Combine($PWD.ProviderPath, $Destination, $relative)
        $null = New-Item -Path (Split-Path $target) -ItemType Directory -Force
        Copy-Item -LiteralPath $file.FullName -Destination $target -Force
    }
}

function New-BuiltModule {
    param (
        [hashtable]$Build,
        [pscustomobject]$Version,
        [string]$ReleaseNotes
    )

    foreach ($module in $Build.Modules) {
        $root = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($ProjectRoot, $module.Path))
        $source = Join-Path $root 'src'
        $target = Join-Path $PWD.ProviderPath 'modules' $module.Name
        $null = New-Item -Path $target -ItemType Directory

        # The readme and the license. A module in a subdirectory can use the license of the project.
        $documents = @(Get-ChildItem -LiteralPath $root -File | Where-Object Name -Match '^(readme\.md|license(\.\w+)?)$')
        if ($documents.Name -notmatch '^license') {
            $documents += Get-ChildItem -LiteralPath $ProjectRoot -File | Where-Object Name -Match '^license(\.\w+)?$'
        }
        $documents | Copy-Item -Destination $target

        $rootModule = Join-Path $target "$($module.Name).psm1"
        $names = @{ public = @(); private = @() }
        if (Test-Path -LiteralPath "$source/$($module.Name).psm1") {
            Copy-Item -LiteralPath "$source/$($module.Name).psm1" -Destination $target
            if (Test-Path -LiteralPath "$source/internal") { Copy-Item -LiteralPath "$source/internal" -Destination $target -Recurse }

            $loader = foreach ($folder in 'public', 'private') {
                foreach ($file in Get-ChildItem "$([WildcardPattern]::Escape($source))/$folder/*.ps1" -ErrorAction Ignore) {
                    $null = New-Item "$target/$folder" -ItemType Directory -Force
                    Copy-Item -LiteralPath $file.FullName -Destination "$target/$folder"
                    $names[$folder] += $file.BaseName
                    '. "$PSScriptRoot/{0}/{1}"' -f $folder, $file.Name
                }
            }
            if ($loader) {
                $text = (Get-Content -LiteralPath $rootModule -Raw) ?? ''
                if ($text -and !$text.EndsWith("`n")) { Add-Content -LiteralPath $rootModule '' }
                $loader | Add-Content -LiteralPath $rootModule
            }
        }

        $module.DotNet | ForEach-Object { Publish-DotNetProject -Project $_ -Module $module -Version $Version -Destination $target }

        foreach ($entry in $module.Files) {
            $map = $entry -is [hashtable] ? $entry : @{ $entry = '.' }
            foreach ($key in $map.get_Keys()) {
                $path = Join-Path $root $key.TrimEnd('?')
                if ($key.EndsWith('?') -and !(Test-Path -LiteralPath $path)) { continue }
                foreach ($folder in $map[$key]) {
                    $destination = Join-Path $target $folder
                    $null = New-Item $destination -ItemType Directory -Force
                    Copy-Item -LiteralPath $path -Destination $destination -Recurse -Force
                }
            }
        }

        if ($module.Manifest -is [string]) {
            Copy-Item -LiteralPath (Join-Path $root $module.Manifest) -Destination $target
        }
        else {
            $manifest = @{ FunctionsToExport = $names.public; ModuleVersion = $Version.ModuleVersion }
            if (Test-Path -LiteralPath $rootModule) { $manifest.RootModule = "$($module.Name).psm1" }
            if ($Version.Prerelease) { $manifest.Prerelease = $Version.Prerelease }
            if ($ReleaseNotes) { $manifest.ReleaseNotes = $ReleaseNotes }
            foreach ($key in $module.Manifest.get_Keys()) { $manifest[$key] = $module.Manifest[$key] }
            New-ModuleManifest -Path (Join-Path $target "$($module.Name).psd1") @manifest
        }

        Write-Host "Assembled $($module.Name)"
        Get-Item -LiteralPath $target
    }
}

function Publish-DotNetProject {
    param (
        [hashtable]$Project,
        [hashtable]$Module,
        [pscustomobject]$Version,
        [string]$Destination
    )

    # Build in a copy of src, because .NET writes its intermediate files next to the source
    $source = Join-Path $Module.Path 'src'
    if (!(Test-Path "./source/$source")) { Copy-ProjectItem -Path $source -Destination source }
    $path = Join-Path './source' $Module.Path $Project.Project

    foreach ($framework in $Project.Framework) {
        $output = Join-Path $PWD.ProviderPath 'dotnet' ([guid]::NewGuid().ToString('n').Substring(0, 8))
        $arguments = 'publish', $path, '--configuration', 'Release', '--output', $output
        if ($framework) { $arguments += '--framework', $framework }
        if ($Project.SetVersion) { $arguments += "-p:Version=$($Version.Major).$($Version.Minor).$($Version.Build).$($Version.Revision)" }
        # The copy has no .git directory to read the commit from
        $commit = Get-SourceCommit
        if ($commit) { $arguments += "-p:SourceRevisionId=$commit" }
        dotnet @arguments | Write-Host

        $folder = Join-Path $Destination ($Project.Destination ?? $framework ?? '.')
        foreach ($file in Get-ChildItem -LiteralPath $output -Recurse -File) {
            if (!($Project.Include | Where-Object { $file.Name -like $_ })) { continue }
            if ($Project.Exclude | Where-Object { $file.Name -like $_ }) { continue }
            $target = Join-Path $folder ([System.IO.Path]::GetRelativePath($output, $file.FullName))
            $null = New-Item (Split-Path $target) -ItemType Directory -Force
            Copy-Item -LiteralPath $file.FullName -Destination $target
        }
    }
}

function Get-SourceCommit {
    if (!(Get-Command git -CommandType Application -ErrorAction Ignore)) { return }
    $PSNativeCommandUseErrorActionPreference = $false
    $commit = git -C $ProjectRoot rev-parse HEAD 2>$null
    if ($LASTEXITCODE -eq 0) { $commit }
}

function Get-PrebuiltModule {
    param ([hashtable]$Build)

    foreach ($module in $Build.Modules) {
        $path = [System.IO.Path]::Combine($ProjectRoot, $Build.OutputPath, $module.Name)
        if (!(Test-Path -LiteralPath $path)) { throw "There is no built module in '$path'. Run the task Build first, or do not use -Prebuilt." }
        Get-Item -LiteralPath $path
    }
}

# Runs the tests of the modules in another process and throws if one fails.
function Invoke-ModuleTest {
    param (
        [Parameter(Mandatory)]
        [hashtable]$Build,

        [Parameter(Mandatory)]
        [System.IO.DirectoryInfo[]]$Module,

        # The default is the path in the test settings
        [string[]]$Path,

        # For a pipeline, where a skipped test would go unnoticed
        [switch]$FailOnSkip
    )

    # Tests find the modules at the same relative path as in the project
    $output = Join-Path $PWD.ProviderPath $Build.OutputPath
    $null = New-Item $output -ItemType Directory -Force
    $Module | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $output -Recurse -Force }

    $all = $Build.Test.Path
    if (!$all) {
        $all = $Build.Modules | ForEach-Object { Join-Path $_.Path 'test' } | Where-Object { Test-Path -LiteralPath (Join-Path $ProjectRoot $_) }
    }
    if (!$all) { throw 'There are no tests. Add the directory test, or use the test setting Path.' }
    @($all) + $Build.Test.Include | ForEach-Object { Copy-ProjectItem -Path $_ -Destination . }
    if (!$Path) { $Path = $all }

    $config = @{
        Output      = $output
        Environment = $Build.Test.Environment
        FailOnSkip  = [bool]$FailOnSkip
        Install     = @(
            @{ Name = 'Pester'; Minimum = $Build.Test.MinimumPester; Maximum = $Build.Test.MaximumPester }
            Get-RequiredModule -Module $Module
        )
    }

    # One process installs the modules, because parallel ones would get in the way of each other
    Invoke-TestProcess -Shell $Build.TestShell -Config $config

    if (!$Build.Test.Parallel) {
        $config.Path = @($Path)
        $config.ResultPath = Join-Path $PWD.ProviderPath 'testResults.xml'
        try { Invoke-TestProcess -Shell $Build.TestShell -Config $config }
        finally { if (Test-Path ./testResults.xml) { Export-TaskItem ./testResults.xml } }
        return
    }

    if ($IsWindows -and !(Test-Path HKCU:\Software\Pester)) {
        # Pester creates this key for TestRegistry. Parallel first runs would collide on it.
        $null = New-Item HKCU:\Software\Pester
    }
    $files = foreach ($item in $Path) { (Test-Path $item -PathType Container) ? (Get-ChildItem $item -Filter *.Tests.ps1) : (Get-Item $item) }
    if (!$files) { throw 'No test files were found.' }
    $shell = $Build.TestShell
    $command = ${function:Invoke-TestProcess}.ToString()
    $script = Join-Path $PSScriptRoot 'Invoke-Test.ps1'
    $files | ForEach-Object -ThrottleLimit $Build.Test.Parallel -Parallel {
        $config = ($using:config).Clone()
        $config.Path = @($_.FullName)
        $file = $_.Name
        $failed = $false
        # Collect the lines one by one, to keep them when the process fails
        $lines = [System.Collections.Generic.List[string]]::new()
        try {
            & ([scriptblock]::Create($using:command)) -Shell $using:shell -Config $config -Script $using:script -PassThru *>&1 |
                ForEach-Object { $lines.Add("$_") }
        }
        catch { $failed = $true }
        [pscustomobject]@{ File = $file; Text = $lines -join "`n"; Failed = $failed }
    } | ForEach-Object {
        Write-Host $_.Text
        if ($_.Failed) { $_.File }
    } | Set-Variable failed
    if ($failed) { throw "Tests failed in: $($failed -join ', ')" }
    Write-Host "All $(@($files).Count) test files passed."
}

function Invoke-TestProcess {
    param (
        [string]$Shell,
        [hashtable]$Config,
        [string]$Script = (Join-Path $PSScriptRoot 'Invoke-Test.ps1'),
        [switch]$PassThru
    )

    $PSNativeCommandUseErrorActionPreference = $false
    $file = Join-Path $PWD.ProviderPath "test-$([guid]::NewGuid().ToString('n')).json"
    $Config | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $file
    $arguments = @('-NoProfile', '-NonInteractive')
    if ($IsWindows) { $arguments += '-ExecutionPolicy', 'Bypass' }
    $arguments += '-File', $Script, $file
    if ($PassThru) { & $Shell @arguments } else { & $Shell @arguments | Write-Host }
    if ($LASTEXITCODE -ne 0) { throw 'The tests failed.' }
}

# Returns the modules to install before the built modules can be loaded.
function Get-RequiredModule {
    param ([System.IO.DirectoryInfo[]]$Module)

    foreach ($folder in $Module) {
        $manifest = Import-PowerShellDataFile -LiteralPath (Join-Path $folder.FullName "$($folder.Name).psd1")
        foreach ($required in $manifest.RequiredModules) {
            $name = $required -is [string] ? $required : $required.ModuleName
            if ($name -in $Module.Name) { continue }
            @{
                Name    = $name
                Minimum = $required.RequiredVersion ?? $required.ModuleVersion ?? '0.0'
                Maximum = $required.RequiredVersion ?? $required.MaximumVersion
            }
        }
    }
}

# Installs the required modules in this version of PowerShell, and adds the built ones to the module path.
function Install-RequiredModule {
    param ([System.IO.DirectoryInfo[]]$Module, [object[]]$Extra)

    $install = @(Get-RequiredModule -Module $Module) + $Extra | Where-Object { $_ }
    if ($install) { Invoke-TestProcess -Shell (Get-Process -Id $PID).Path -Config @{ Install = @($install) } }
}

function New-ModuleDoc {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    param (
        [hashtable]$Build,
        [System.IO.DirectoryInfo[]]$Module
    )

    $documented = @($Build.Modules | Where-Object { $_.Docs })
    if (!$documented) { throw "No module has the setting Docs, the directory for its documentation." }

    Install-RequiredModule -Module $Module -Extra @{ Name = 'Build-Docs'; Minimum = '0.2.1'; Maximum = $null }
    Import-Module Build-Docs -Global
    # A module can require another one of this build, so load them in the order of the settings
    foreach ($folder in $Module) { Import-Module $folder.FullName -Global }

    foreach ($setting in $documented) {
        $folder = Join-Path 'docs' $setting.Name
        $null = New-Item $folder -ItemType Directory

        $help = Get-HelpModuleData $setting.Name
        $aliases = Get-Alias | Where-Object Source -EQ $setting.Name
        $doc = $help | New-HelpDoc |
            Add-ModuleProperty Name -H1 |
            Add-ModuleProperty Description |
            Add-HelpDocText 'Commands' -H2 |
            Add-ModuleCommand -AsLinks
        if ($aliases) { $doc = $doc | Add-HelpDocText 'Aliases' -H2 }
        $doc | Out-HelpDoc -Path "$folder/README.md"
        $aliases | ForEach-Object { '- `{0}` -> `{1}`' -f $_.Name, $_.Definition } | Add-Content "$folder/README.md"

        foreach ($command in $help.Commands) {
            $doc = New-HelpDoc -HelpModuleData $help
            $doc.Text = $command.ToMD()
            $doc | Out-HelpDoc -Path "$folder/$($command.Name).md"
        }
        Export-TaskItem "$folder/*" (Join-Path $setting.Path $setting.Docs)
    }
}

function Publish-BuiltModule {
    param (
        [System.IO.DirectoryInfo[]]$Module,

        # The default is the environment variable PSPublishApiKey. bob hides the key only if it is a secure string.
        [securestring]$ApiKey
    )

    if (!$ApiKey -and $env:PSPublishApiKey) { $ApiKey = [System.Net.NetworkCredential]::new('', $env:PSPublishApiKey).SecurePassword }
    if (!$ApiKey) { throw 'Set the environment variable PSPublishApiKey to an API key of the repository to publish to.' }
    $repository = $env:PSPublishRepo ? $env:PSPublishRepo : 'PSGallery'

    # Publishing checks that the required modules can be found, also those of this build
    Install-RequiredModule -Module $Module
    $modulePath = $env:PSModulePath
    $env:PSModulePath = $Module[0].Parent.FullName + [System.IO.Path]::PathSeparator + $modulePath
    try {
        foreach ($folder in $Module) {
            Write-Host "Publishing $($folder.Name) to $repository"
            # Publish-Module accepts only plain text
            Publish-Module -Path $folder.FullName -Repository $repository -NuGetApiKey (ConvertFrom-SecureString $ApiKey -AsPlainText)
        }
    }
    finally { $env:PSModulePath = $modulePath }
}

Export-ModuleMember -Function Get-BuildVersion, Get-ReleaseNote, New-BuiltModule, Get-PrebuiltModule, Invoke-ModuleTest,
    Install-RequiredModule, New-ModuleDoc, Publish-BuiltModule
