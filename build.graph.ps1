#! /usr/bin/pwsh

<#
.SYNOPSIS
    Builds bob with bob: the tasks of build.ps1 as a task graph.
.DESCRIPTION
    Uses the module in publish/bob, and runs ./build.ps1 build first if there is none.

    Test, Docs and Publish use a newly assembled module, not the one in publish/bob. Only Clean and Build change that.
.EXAMPLE
    ./build.graph.ps1 Build, Test

    Builds and tests at the same time.
.EXAMPLE
    ./build.graph.ps1 Publish

    Publishes to the PowerShell Gallery if the tests pass. Needs the environment variable PSPublishApiKey.
#>
[CmdletBinding()]
param (
    [Parameter(Position = 0)]
    [ValidateSet('Clean', 'Build', 'Test', 'Changelog', 'Publish', 'Docs')]
    [string[]]
    $Target = 'Build',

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
    $Prerelease,

    [ValidateSet('Auto', 'Tty', 'Plain', 'None')]
    [string]
    $Progress = 'Auto'
)

if ($Target -contains 'Publish' -and !$env:PSPublishApiKey) {
    throw 'Set the environment variable PSPublishApiKey to an API key of the PowerShell Gallery.'
}

if (!(Test-Path "$PSScriptRoot/publish/bob/bob.psd1")) { & "$PSScriptRoot/build.ps1" build }
Import-Module "$PSScriptRoot/publish/bob" -Force

$graph = TaskGraph -ProjectRoot $PSScriptRoot {

    # Version arguments win over nbgv. Without either, this is a local 0.0 build.
    Task Version {
        $version = @{ Major = 0; Minor = 0; Build = 0; Revision = 0; Prerelease = '' }
        if (Get-Command nbgv -CommandType Application -ErrorAction Ignore) {
            $nbgv = nbgv get-version --project $ProjectRoot --format json | ConvertFrom-Json
            $version.Major = $nbgv.VersionMajor
            $version.Minor = $nbgv.VersionMinor
            $version.Build = $nbgv.BuildNumber
            $version.Revision = $nbgv.VersionRevision
        }
        $arguments = $using:VersionArguments
        foreach ($name in $arguments.Keys) { $version[$name] = $arguments[$name] }
        [pscustomobject]$version
    }

    # The section of Changelog.md for this version, such as "## 1.0". It covers every 1.0.x release.
    Task Changelog {
        $current = $using:Version
        if (!$current.Major -and !$current.Minor) {
            Write-Host 'A 0.0 build has no release notes'
            return
        }

        $heading = "## $($current.Major).$($current.Minor)"
        $found = $false
        $lines = foreach ($line in Get-Content "$ProjectRoot/Changelog.md") {
            if ($line -match '^## ') { $found = $line.Trim() -eq $heading }
            elseif ($found) { $line }
        }
        $notes = ($lines -join "`n").Trim()
        if (!$notes) { throw "Changelog.md needs a '$heading' section. It becomes the release notes on the PowerShell Gallery." }
        $notes
    }

    # Assembles the module in the directory of the task
    Task Module {
        Import-TaskItem ./src, ./readme.md, ./LICENSE
        $null = New-Item ./bob/public, ./bob/private -ItemType Directory
        Copy-Item ./src/bob.psm1, ./src/bob.format.ps1xml, ./readme.md, ./LICENSE -Destination ./bob

        # The internal scripts run in the runspaces of tasks, so the module does not load them
        Copy-Item ./src/internal -Destination ./bob -Recurse

        foreach ($folder in 'public', 'private') {
            foreach ($function in Get-ChildItem "./src/$folder/*.ps1") {
                Copy-Item $function -Destination "./bob/$folder"
                '. "$PSScriptRoot/{0}/{1}"' -f $folder, $function.Name | Add-Content ./bob/bob.psm1
            }
        }

        $current = $using:Version
        $manifest = @{
            Path                 = './bob/bob.psd1'
            Author               = 'Chris Hunt'
            CompanyName          = 'Chris Hunt'
            Copyright            = '(c) Chris Hunt. All rights reserved.'
            CompatiblePSEditions = 'Core'
            Description          = 'Run tasks in parallel as a graph. A task depends on the tasks whose output it uses.'
            GUID                 = 'dec0b26e-c0c3-4486-9613-b5dbf80b5094'
            FunctionsToExport    = (Get-ChildItem ./src/public/*.ps1).BaseName
            CmdletsToExport      = @()
            VariablesToExport    = @()
            AliasesToExport      = 'Task', 'TaskGraph'
            FormatsToProcess     = 'bob.format.ps1xml'
            ModuleVersion        = [version]::new($current.Major, $current.Minor, $current.Build, $current.Revision)
            PowerShellVersion    = '7.6'
            LicenseUri           = 'https://github.com/cdhunt/bob/blob/main/LICENSE'
            ProjectUri           = 'https://github.com/cdhunt/bob'
            RootModule           = 'bob.psm1'
            Tags                 = 'build', 'task', 'graph', 'dag', 'parallel'
        }
        if ($current.Prerelease) {
            # The PowerShell Gallery accepts a prerelease label only with a version of three parts
            $manifest.ModuleVersion = [version]::new($current.Major, $current.Minor, $current.Build)
            $manifest.Prerelease = $current.Prerelease
        }
        if ($using:Changelog) { $manifest.ReleaseNotes = $using:Changelog }
        New-ModuleManifest @manifest

        Get-Item ./bob
    }

    # Deleting is not an export, so this uses the absolute path
    Task Clean {
        $publish = "$ProjectRoot/publish/bob"
        if (Test-Path -LiteralPath $publish) { Remove-Item -LiteralPath $publish -Recurse -Force }
    }

    Task Build -DependsOn Clean {
        Export-TaskItem $using:Module ./publish -PassThru
    }

    Task Test {
        if (!(Get-Module Pester -ListAvailable | Where-Object { $_.Version -ge '6.3.0' -and $_.Version -lt '7.0.0' })) {
            Install-PSResource -Name Pester -Version '[6.3.0,7.0.0)' -Repository PSGallery -TrustRepository
        }

        # The tests load the module from ../publish/bob
        Import-TaskItem ./test
        $null = New-Item ./publish -ItemType Directory
        Copy-Item $using:Module -Destination ./publish -Recurse

        # Test in a child process, because the tests load another copy of the module that runs this task.
        # This is text because the output of a script block would arrive late, and twice.
        $command = @'
            Import-Module Pester -MinimumVersion 6.3.0 -MaximumVersion 6.999.999
            Invoke-Pester -Configuration (New-PesterConfiguration -Hashtable @{
                Run        = @{ Path = 'test'; Exit = $true }
                TestResult = @{ Enabled = $true; OutputFormat = 'NUnitXml' }
                Output     = @{ Verbosity = 'Detailed' }
            })
'@
        try {
            & (Get-Process -Id $PID).Path -NoProfile -Command $command | Write-Host
        }
        finally {
            if (Test-Path ./testResults.xml) { Export-TaskItem ./testResults.xml }
        }
    }

    Task Docs {
        if (!(Get-Module Build-Docs -ListAvailable | Where-Object Version -GE 0.2.0.2)) {
            Install-Module -Name Build-Docs -MinimumVersion 0.2.0.2 -Confirm:$false -Force
        }
        Import-Module Build-Docs
        Import-Module $using:Module
        $null = New-Item ./docs -ItemType Directory

        $help = Get-HelpModuleData bob
        $help | New-HelpDoc |
            Add-ModuleProperty Name -H1 |
            Add-ModuleProperty Description |
            Add-HelpDocText 'Commands' -H2 |
            Add-ModuleCommand -AsLinks |
            Out-HelpDoc -Path ./docs/README.md

        foreach ($command in $help.Commands) {
            $doc = New-HelpDoc -HelpModuleData $help
            $doc.Text = $command.ToMD()
            $doc | Out-HelpDoc -Path "./docs/$($command.Name).md"
        }
        Export-TaskItem ./docs
    }

    Task Publish -DependsOn Test {
        $repository = $env:PSPublishRepo ? $env:PSPublishRepo : 'PSGallery'
        Publish-Module -Path $using:Module -Repository $repository -NuGetApiKey $env:PSPublishApiKey
    }
}

$versionArguments = @{}
foreach ($name in 'Major', 'Minor', 'Build', 'Revision', 'Prerelease') {
    if ($PSBoundParameters.ContainsKey($name)) { $versionArguments[$name] = $PSBoundParameters[$name] }
}

$result = $graph | Invoke-TaskGraph -Target $Target -Parameter @{ VersionArguments = $versionArguments } -Progress $Progress -ErrorAction Stop
if ($Target -contains 'Changelog') { $result.Tasks.Changelog.Output }
else { $result.Tasks.Values }
