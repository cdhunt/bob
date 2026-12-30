#! /usr/bin/pwsh

<#
.SYNOPSIS
    Builds, tests and publishes bob and bob.builder.
.EXAMPLE
    ./build.ps1 Build, Test
#>
[CmdletBinding()]
param (
    # Version, Changelog, Module, Clean, Build, Test, Docs or Publish
    [Parameter(Position = 0)]
    [string[]] $Target = 'Build',

    [version] $Version,

    [string] $Prerelease,

    # Test or publish the modules in publish/, instead of assembling them
    [switch] $Prebuilt,

    [string] $Progress = 'Auto'
)

& "$PSScriptRoot/bootstrap.ps1"

$common = @{
    Author               = 'Chris Hunt'
    CompanyName          = 'Chris Hunt'
    Copyright            = '(c) Chris Hunt. All rights reserved.'
    CompatiblePSEditions = 'Core'
    PowerShellVersion    = '7.6'
    CmdletsToExport      = @()
    VariablesToExport    = @()
    LicenseUri           = 'https://github.com/cdhunt/bob/blob/main/LICENSE'
    ProjectUri           = 'https://github.com/cdhunt/bob'
    IconUri              = 'https://raw.githubusercontent.com/cdhunt/bob/main/assets/icon.png'
}

$settings = @(
    @{
        Name     = 'bob'
        Docs     = 'docs'
        Files    = 'src/bob.format.ps1xml'
        Manifest = $common + @{
            GUID             = 'dec0b26e-c0c3-4486-9613-b5dbf80b5094'
            Description      = 'Run tasks in parallel as a graph. A task depends on the tasks whose output it uses.'
            AliasesToExport  = 'Task', 'TaskGraph'
            FormatsToProcess = 'bob.format.ps1xml'
            Tags             = 'build', 'task', 'graph', 'dag', 'parallel'
        }
    }
    @{
        Name     = 'bob.builder'
        Path     = 'builder'
        Docs     = 'docs'
        Manifest = $common + @{
            GUID            = '6f0b7f0e-2b43-4c55-9d0c-0a4c0a1f7f53'
            Description     = 'Build, test and publish PowerShell modules with a bob task graph.'
            AliasesToExport = @()
            RequiredModules = @(@{ ModuleName = 'bob'; ModuleVersion = '1.0.3' })
            Tags            = 'build', 'module', 'test', 'publish'
        }
    }
)

$PSBoundParameters.Remove('Target') | Out-Null
Invoke-ModuleBuild $Target @PSBoundParameters -Settings $settings -Changelog Changelog.md -Test @{ Include = 'skills' }
