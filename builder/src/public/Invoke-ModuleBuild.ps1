<#
.SYNOPSIS
    Builds, tests and publishes PowerShell modules with a bob task graph.
.DESCRIPTION
    Has the tasks that most module repositories need:

    Version    The version from -Version. Without it, from Nerdbank.GitVersioning (nbgv) if it is installed and the
               project is a git repository, or else from the file version.json.
    Changelog  The release notes of this version from the changelog.
    Prepare    Does nothing. Replace it to download or generate files before the modules are assembled.
    Module     Assembles the modules in a temporary directory. Its output is their directories.
    Clean      Deletes the modules from the output directory.
    Build      Copies the assembled modules to the output directory.
    Test       Tests the assembled modules with Pester, in another process.
    Docs       Writes the help of the modules as Markdown.
    Publish    Publishes the modules if the tests pass. Needs the environment variable PSPublishApiKey, and hides its
               value in logs and errors. To publish to another repository than the PowerShell Gallery, set
               PSPublishRepo to its name.

    Add tasks with -Tasks. A task with the name of a standard task replaces it.
.PARAMETER Target
    The tasks to run, together with the tasks they depend on. The default is Build.
.PARAMETER Settings
    A hashtable for each module of the project. Only Name is required.

    Name      The name of the module and its directory.
    Path      The directory of the module in the project. The default is the project root.
    Manifest  A hashtable with parameters of New-ModuleManifest, or the path of an existing manifest. A generated
              manifest gets the version and release notes. It exports the functions in src/public.
    Files     More files or directories to copy to the module. Use a hashtable to choose the directories in the
              module: @{ 'src/en-US' = 'net8.0' }. If a file is optional, end its path with a question mark.
    DotNet    A hashtable for each C# project: Project, Framework, Destination, Include, Exclude and SetVersion.
    Docs      The directory for the output of the task Docs.

    Paths are relative to Path. These files need no settings: src/<Name>.psm1, src/public, src/private, src/internal,
    the readme and the license. The build adds lines to the .psm1 file that load the functions in public and private.
.PARAMETER Tasks
    More task definitions. They can use $using:Version, $using:Module and the other standard tasks. To use the
    commands of the standard tasks, such as Invoke-ModuleTest, start with: Import-Module $using:Builder
.PARAMETER Test
    How to run the tests. Paths are relative to the project root.

    Path         Test files or directories. The default is the directory test of each module.
    Include      More files that the tests need. The tests run in a copy, not in the project.
    Parallel     The number of test files to run at the same time, each in its own process. The default is to run all
                 files in one process, which also creates testResults.xml.
    Environment  Environment variables. {Output} stands for the directory that has the modules.
    MinimumPester, MaximumPester
                 The versions of Pester to use. The default is version 6, starting with 6.3.0.
.PARAMETER Changelog
    The path of the changelog. Its section for the version, such as "## 1.0" or "## v1.0.2", becomes the release notes.
    Without this parameter, there are no release notes.
.PARAMETER OutputPath
    The directory for the built modules. The default is publish.
.PARAMETER ProjectRoot
    The default is the directory of the script that calls this command.
.PARAMETER Version
    The version of the modules. The default comes from nbgv or version.json, or is 0.0.0.0.
.PARAMETER Prerelease
    The prerelease label.
.PARAMETER Prebuilt
    Uses the modules in the output directory instead of assembling them, for a pipeline that builds them in an earlier
    job. Publish then does not run the tests again, and Clean and Build are not available.
.PARAMETER TestShell
    The program that runs the tests. The default is this version of PowerShell. Use powershell for Windows PowerShell.
.PARAMETER Parameter
    Values for your own tasks, as in Invoke-TaskGraph.
.PARAMETER Progress
    How to show the progress, as in Invoke-TaskGraph.
.EXAMPLE
    Invoke-ModuleBuild Build, Test -Settings @{
        Name     = 'Greeter'
        Manifest = @{ GUID = '1b0c5a9e-6ab1-4b7c-9d0e-3f2f6f0c1a55'; Author = 'Me'; Description = 'Says hello.' }
    }

    Builds and tests a script module.
.EXAMPLE
    Invoke-ModuleBuild Pack -Settings $settings -Tasks {
        Task Pack { Compress-Archive $using:Module module.zip; Export-TaskItem module.zip }
    }

    Runs a task of your own that uses the assembled module.
#>
function Invoke-ModuleBuild {
    [CmdletBinding()]
    param (
        [Parameter(Position = 0)]
        [ValidateNotNullOrEmpty()]
        [string[]]
        $Target = 'Build',

        [Parameter(Mandatory)]
        [hashtable[]]
        $Settings,

        [scriptblock]
        $Tasks,

        [hashtable]
        $Test = @{},

        [string]
        $Changelog,

        [ValidateNotNullOrEmpty()]
        [string]
        $OutputPath = 'publish',

        [string]
        $ProjectRoot = $MyInvocation.PSScriptRoot,

        [version]
        $Version,

        [string]
        $Prerelease,

        [switch]
        $Prebuilt,

        [string]
        $TestShell,

        [hashtable]
        $Parameter = @{},

        [ValidateSet('Auto', 'Tty', 'Plain', 'None')]
        [string]
        $Progress = 'Auto'
    )

    if (!$ProjectRoot) { $ProjectRoot = (Get-Location -PSProvider FileSystem).ProviderPath }

    $build = @{
        Modules    = @(Resolve-ModuleSetting -Settings $Settings)
        Test       = Resolve-TestSetting -Test $Test
        Changelog  = $Changelog
        OutputPath = $OutputPath
        Version    = $Version
        Prerelease = $Prerelease
        TestShell  = $TestShell ? $TestShell : (Get-Process -Id $PID).Path
    }

    $custom = @(if ($Tasks) { & $Tasks })
    $graph = New-TaskGraph -ProjectRoot $ProjectRoot {
        New-StandardTask -Prebuilt:$Prebuilt | Where-Object Name -NotIn $custom.Name
        $custom
    }

    # A secure string, so that bob hides the key in logs and errors
    if ($env:PSPublishApiKey) { $build.PublishApiKey = [System.Net.NetworkCredential]::new('', $env:PSPublishApiKey).SecurePassword }

    # Fail now, not after the tests. A task of your own can work without the key.
    if ($Target -contains 'Publish' -and $custom.Name -notcontains 'Publish' -and !$env:PSPublishApiKey) {
        throw 'Set the environment variable PSPublishApiKey to an API key of the repository to publish to.'
    }

    $values = @{ BuildSettings = $build; Builder = $script:TaskModule } + $Parameter
    $result = $graph | Invoke-TaskGraph -Target $Target -Parameter $values -Progress $Progress -ErrorAction Stop

    # The release notes are text for a file or another command, so return nothing else with them
    if ($Target.Count -eq 1 -and $Target[0] -eq 'Changelog') { $result.Tasks.Changelog.Output }
    else { $result.Tasks.Values }
}
