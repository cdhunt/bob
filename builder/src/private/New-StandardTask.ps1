# Returns the tasks that every build has. The work is in internal/BuildTasks.psm1.
function New-StandardTask {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    param ([switch]$Prebuilt)

    New-GraphTask Version {
        Import-Module $using:Builder
        Get-BuildVersion -Build $using:BuildSettings
    }

    New-GraphTask Changelog {
        Import-Module $using:Builder
        Get-ReleaseNote -Path ($using:BuildSettings).Changelog -Version $using:Version
    }

    New-GraphTask Prepare { }

    if ($Prebuilt) {
        New-GraphTask Module {
            Import-Module $using:Builder
            Get-PrebuiltModule -Build $using:BuildSettings
        }

        # An earlier job of the pipeline has tested these modules
        New-GraphTask Publish {
            Import-Module $using:Builder
            Publish-BuiltModule -Module $using:Module -ApiKey ($using:BuildSettings).PublishApiKey
        }
    }
    else {
        New-GraphTask Module -DependsOn Prepare {
            Import-Module $using:Builder
            New-BuiltModule -Build $using:BuildSettings -Version $using:Version -ReleaseNotes $using:Changelog
        }

        # Deleting is not an export, so this uses absolute paths
        New-GraphTask Clean {
            foreach ($module in ($using:BuildSettings).Modules) {
                $path = [System.IO.Path]::Combine($ProjectRoot, ($using:BuildSettings).OutputPath, $module.Name)
                if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path -Recurse -Force }
            }
        }

        New-GraphTask Build -DependsOn Clean {
            Export-TaskItem $using:Module ($using:BuildSettings).OutputPath -PassThru
        }

        New-GraphTask Publish -DependsOn Test {
            Import-Module $using:Builder
            Publish-BuiltModule -Module $using:Module -ApiKey ($using:BuildSettings).PublishApiKey
        }
    }

    New-GraphTask Test {
        Import-Module $using:Builder
        Invoke-ModuleTest -Build $using:BuildSettings -Module $using:Module
    }

    New-GraphTask Docs {
        Import-Module $using:Builder
        New-ModuleDoc -Build $using:BuildSettings -Module $using:Module
    }
}
