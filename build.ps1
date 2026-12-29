#! /usr/bin/pwsh

[CmdletBinding()]
param (
    [Parameter(Position = 0)]
    [ValidateSet('clean', 'build', 'test', 'changelog', 'publish', 'docs')]
    [string[]]
    $Task,

    [Parameter(Position = 1)]
    [int]
    $Major,

    [Parameter(Position = 2)]
    [int]
    $Minor,

    [Parameter(Position = 3)]
    [int]
    $Build,

    [Parameter(Position = 4)]
    [int]
    $Revision,

    [Parameter(Position = 5)]
    [string]
    $Prerelease
)

if ( (Get-Command 'nbgv' -CommandType Application -ErrorAction SilentlyContinue) ) {
    if (!$PSBoundParameters.ContainsKey('Major')) { $Major = $(nbgv get-version -v VersionMajor) }
    if (!$PSBoundParameters.ContainsKey('Minor')) { $Minor = $(nbgv get-version -v VersionMinor) }
    if (!$PSBoundParameters.ContainsKey('Build')) { $Build = $(nbgv get-version -v BuildNumber) }
    if (!$PSBoundParameters.ContainsKey('Revision')) { $Revision = $(nbgv get-version -v VersionRevision) }
}

$module = 'bob'
$parent = $PSScriptRoot
$src = Join-Path $parent -ChildPath "src"
$docs = Join-Path $parent -ChildPath "docs"
$publish = [System.IO.Path]::Combine($parent, "publish", $module)

Write-Host "src: $src"
Write-Host "docs: $docs"
Write-Host "publish: $publish"
Write-Host "ps: $($PSVersionTable.PSVersion)"

$manifest = @{
    Path                 = Join-Path -Path $publish -ChildPath "$module.psd1"
    Author               = 'Chris Hunt'
    CompanyName          = 'Chris Hunt'
    Copyright            = '(c) Chris Hunt. All rights reserved.'
    CompatiblePSEditions = "Core"
    Description          = 'Run tasks in parallel as a graph. A task depends on the tasks whose output it uses.'
    GUID                 = 'dec0b26e-c0c3-4486-9613-b5dbf80b5094'
    FunctionsToExport    = @()
    CmdletsToExport      = @()
    VariablesToExport    = @()
    AliasesToExport      = @('Task', 'TaskGraph')
    FormatsToProcess     = "$module.format.ps1xml"
    ModuleVersion        = [version]::new($Major, $Minor, $Build, $Revision)
    PowerShellVersion    = '7.6'
    LicenseUri           = "https://github.com/cdhunt/$module/blob/main/LICENSE"
    ProjectUri           = "https://github.com/cdhunt/$module"
    RootModule           = "$module.psm1"
    Tags                 = @('build', 'task', 'graph', 'dag', 'parallel')
}

function Clean {
    param ()

    if (Test-Path $publish) {
        Remove-Item -Path $publish -Recurse -Force
    }
}

function Build {
    param ()

    New-Item -Path $publish -ItemType Directory -ErrorAction SilentlyContinue | Out-Null

    Copy-Item -Path @("$src/$module.psm1", "$src/$module.format.ps1xml", "$parent/readme.md", "$parent/LICENSE") -Destination $publish

    # The internal scripts run in the runspaces of tasks, so the module does not load them
    Copy-Item -Path "$src/internal" -Destination $publish -Recurse

    foreach ($folder in 'public', 'private') {
        New-Item -Path "$publish/$folder" -ItemType Directory -ErrorAction SilentlyContinue | Out-Null
        foreach ($function in Get-ChildItem -Path "$src/$folder/*.ps1") {
            Copy-Item -Path $function.FullName -Destination "$publish/$folder/$($function.Name)"
            '. "$PSScriptRoot/{0}/{1}"' -f $folder, $function.Name | Add-Content "$publish/$module.psm1"
            if ($folder -eq 'public') { $manifest.FunctionsToExport += $function.BaseName }
        }
    }

    if ($Prerelease) {
        # The PowerShell Gallery accepts a prerelease label only with a version of three parts
        $manifest.ModuleVersion = [version]::new($Major, $Minor, $Build)
        $manifest.Add('Prerelease', $Prerelease)
    }

    # The PowerShell Gallery only shows release notes that are in the manifest.
    # Without nbgv or a version argument, this is a local 0.0 build that has no notes.
    if ($Major -or $Minor) {
        $manifest.Add('ReleaseNotes', (ChangeLog))
    }

    New-ModuleManifest @manifest
}

function Test {
    param ()

    if (!(Get-Module Pester -ListAvailable | Where-Object { $_.Version -ge '6.3.0' -and $_.Version -lt '7.0.0' })) {
        Install-PSResource -Name Pester -Version '[6.3.0,7.0.0)' -Repository PSGallery -TrustRepository
    }

    # Test in a child process, so that the classes of an earlier build are not in use
    & (Get-Process -Id $PID).Path -NoProfile -WorkingDirectory $parent -Command {
        Import-Module Pester -MinimumVersion 6.3.0 -MaximumVersion 6.999.999
        $config = New-PesterConfiguration -Hashtable @{
            Run        = @{ Path = "test"; Exit = $true }
            TestResult = @{
                Enabled      = $true
                OutputFormat = "NUnitXml"
            }
            Output     = @{ Verbosity = "Detailed" }
        }

        Invoke-Pester -Configuration $config
    }

    # Pass on the child's exit code when a test fails, so CI stops.
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

function ChangeLog {
    param ()

    # The section of Changelog.md for this version, such as "## 1.0". It covers every 1.0.x release.
    $heading = "## $Major.$Minor"
    $found = $false
    $lines = foreach ($line in Get-Content "$parent/Changelog.md") {
        if ($line -match '^## ') { $found = $line.Trim() -eq $heading }
        elseif ($found) { $line }
    }
    $notes = ($lines -join "`n").Trim()

    if (!$notes) { throw "Changelog.md needs a '$heading' section. It becomes the release notes on the PowerShell Gallery." }
    $notes
}

function Publish {
    param ()

    if (!$env:PSPublishApiKey) { throw 'Set the environment variable PSPublishApiKey to an API key of the PowerShell Gallery.' }

    $repo = if ($env:PSPublishRepo) { $env:PSPublishRepo } else { 'PSGallery' }

    Publish-Module -Path $publish -Repository $repo -NuGetApiKey $env:PSPublishApiKey
}

function Docs {
    param ()

    if ($null -eq (Get-Module Build-Docs -ListAvailable | Where-Object { [version]$_.Version -ge [version]"0.2.0.2" })) {
        Install-Module -Name Build-Docs -MinimumVersion 0.2.0.2 -Confirm:$false -Force
    }

    Import-Module Build-Docs
    Import-Module $publish -Force

    New-Item -Path $docs -ItemType Directory -ErrorAction SilentlyContinue | Out-Null

    $help = Get-HelpModuleData $module

    # docs/README.md
    $help | New-HelpDoc |
    Add-ModuleProperty Name -H1 |
    Add-ModuleProperty Description |
    Add-HelpDocText "Commands" -H2 |
    Add-ModuleCommand -AsLinks |
    Out-HelpDoc -Path 'docs/README.md'

    # Individual Commands
    foreach ($command in $help.Commands) {
        $name = $command.Name
        $doc = New-HelpDoc -HelpModuleData $help
        $doc.Text = $command.ToMD()
        $doc | Out-HelpDoc -Path "docs/$name.md"
    }
}

switch ($Task) {
    { $_ -contains 'clean' } {
        Clean
    }
    { $_ -contains 'build' } {
        Clean
        Build
    }
    { $_ -contains 'test' } {
        Test
    }
    { $_ -contains 'changelog' } {
        ChangeLog
    }
    { $_ -contains 'publish' } {
        Publish
    }
    { $_ -contains 'docs' } {
        Docs
    }
    Default {
        Clean
        Build
    }
}
