# bob.builder

Builds, tests and publishes PowerShell modules with a [bob](https://github.com/cdhunt/bob) task graph. The standard tasks are ready to use: a project gives its settings, and adds or replaces tasks where it differs.

[![Build](https://github.com/cdhunt/bob/actions/workflows/powershell.yml/badge.svg?branch=main)](https://github.com/cdhunt/bob/actions/workflows/powershell.yml)
[![PowerShell Gallery](https://img.shields.io/powershellgallery/v/bob.builder)](https://www.powershellgallery.com/packages/bob.builder)
[![Downloads](https://img.shields.io/powershellgallery/dt/bob.builder)](https://www.powershellgallery.com/packages/bob.builder)

## Install

```powershell
Install-PSResource bob.builder
```

Needs PowerShell 7.6 or later. The modules that you build can support older versions.

## Write a build script

Save this as `build.ps1` in the root of the project:

```powershell
param (
    [string[]] $Target = 'Build',
    [version] $Version
)

$PSBoundParameters.Remove('Target') | Out-Null
Invoke-ModuleBuild $Target @PSBoundParameters -Changelog Changelog.md -Settings @{
    Name     = 'Greeter'
    Manifest = @{
        GUID        = '1b0c5a9e-6ab1-4b7c-9d0e-3f2f6f0c1a55'
        Author      = 'Me'
        Description = 'Says hello.'
    }
}
```

Then run `./build.ps1 Build, Test`. The module is in `publish/Greeter`.

These files need no settings:

| Path | Use |
|---|---|
| `src/Greeter.psm1` | The root module. The build adds lines that load the functions. |
| `src/public/*.ps1` | Exported functions, one in each file. |
| `src/private/*.ps1` | Functions for use inside the module. |
| `src/internal` | Copied, but not loaded. |
| `test` | Pester tests. |
| The readme and the license | Copied to the module. |

## Tasks

| Task | |
|---|---|
| `Version` | The value of `-Version`. Without it, asks [nbgv](https://github.com/dotnet/Nerdbank.GitVersioning) if it is installed, or reads `version.json`. |
| `Changelog` | Finds the section of the changelog for the version. It becomes the release notes. |
| `Prepare` | Does nothing. Replace it to download or generate files first. |
| `Module` | Assembles the modules in a temporary directory. |
| `Build` | Copies the modules to `publish`. |
| `Clean` | Deletes the modules from `publish`. `Build` does this first. |
| `Test` | Tests the assembled modules. |
| `Docs` | Writes the help of the modules as Markdown. |
| `Publish` | Publishes the modules if the tests pass. |

## Settings

`-Settings` takes a hashtable for each module, so one project can have several. Run `Get-Help Invoke-ModuleBuild -Full` for all settings.

A module with a C# project and more files:

```powershell
@{
    Name     = 'Greeter'
    Manifest = 'src/Greeter.psd1'                        # an existing manifest instead of a generated one
    Files    = 'src/Greeter.format.ps1xml', 'NOTICE?'   # ? means that the file is optional
    DotNet   = @{ Project = 'src/Greeter.Core'; Framework = 'net8.0' }
}
```

`-Test` changes how the tests run. For example, `-Test @{ Include = 'samples'; Parallel = 4 }` copies `samples` for the tests, and runs four test files at the same time.

## Add or replace tasks

A task of your own can use the standard tasks. If it has the name of a standard task, it replaces that task:

```powershell
Invoke-ModuleBuild $Target -Settings $settings -Tasks {
    Task Prepare {
        Invoke-WebRequest https://example.com/data.json -OutFile data.json
        Export-TaskItem data.json src/internal
    }

    Task Pack {
        Compress-Archive $using:Module "Greeter.$(($using:Version).PackageVersion).zip"
        Export-TaskItem *.zip ./output
    }
}
```

The [readme of bob](https://github.com/cdhunt/bob#readme) explains how tasks work.

## Use it in a pipeline

Build once, then test and publish that build in later jobs with `-Prebuilt`. It uses the modules in `publish` and does not assemble them again:

```powershell
Invoke-ModuleBuild Build -Settings $settings -Version 1.2.3.4   # job 1, stores publish/ as an artifact
Invoke-ModuleBuild Test -Settings $settings -Prebuilt           # job 2, once for each platform
Invoke-ModuleBuild Publish -Settings $settings -Prebuilt        # job 3
```

- With `-Prebuilt`, `Publish` does not run the tests, so make its job wait for the test jobs.
- `Publish` needs an API key in the environment variable `PSPublishApiKey`. If the key appears in a log or an error of any task, it is replaced with `***`. Set `PSPublishRepo` to publish to another repository than the PowerShell Gallery.
- `-TestShell powershell` runs the tests in Windows PowerShell 5.1.
- `Test` installs Pester and the modules in `RequiredModules` for the current user if they are missing.

## Changelog and license

See the [changelog](https://github.com/cdhunt/bob/blob/main/Changelog.md) for the changes in each version. Licensed under the [Apache License 2.0](https://github.com/cdhunt/bob/blob/main/LICENSE).
