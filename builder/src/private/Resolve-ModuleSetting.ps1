# Checks the settings of the modules, and fills in the defaults.
function Resolve-ModuleSetting {
    param ([hashtable[]]$Settings)

    $names = @()
    foreach ($item in $Settings) {
        Assert-SettingName -Setting $item -Allowed Name, Path, Manifest, Files, DotNet, Docs -Kind 'module'
        if (!$item.Name) { throw "The settings of a module need a Name." }
        if ($names -contains $item.Name) { throw "More than one module has the name '$($item.Name)'." }
        $names += $item.Name

        $projects = foreach ($project in $item.DotNet) {
            Assert-SettingName -Setting $project -Allowed Project, Framework, Destination, Include, Exclude, SetVersion -Kind 'DotNet'
            if (!$project.Project) { throw "The DotNet settings of '$($item.Name)' need a Project." }
            @{
                Project     = $project.Project
                Framework   = @($project.Framework)
                Destination = $project.Destination
                Include     = @($project.Include ?? '*')
                Exclude     = @($project.Exclude ?? @('*.json', '*.pdb'))
                SetVersion  = $project.SetVersion ?? $true
            }
        }

        @{
            Name     = $item.Name
            Path     = $item.Path ?? '.'
            Manifest = $item.Manifest ?? @{}
            Files    = @($item.Files | Where-Object { $_ })
            DotNet   = @($projects)
            Docs     = $item.Docs
        }
    }
}

function Resolve-TestSetting {
    param ([hashtable]$Test)

    Assert-SettingName -Setting $Test -Allowed Path, Include, Parallel, Environment, MinimumPester, MaximumPester -Kind 'test'
    @{
        Path          = @($Test.Path | Where-Object { $_ })
        Include       = @($Test.Include | Where-Object { $_ })
        Parallel      = [int]$Test.Parallel
        Environment   = $Test.Environment ?? @{}
        MinimumPester = $Test.MinimumPester ?? '6.3.0'
        MaximumPester = $Test.MaximumPester ?? '6.999.999'
    }
}

# A mistyped setting would otherwise be ignored
function Assert-SettingName {
    param (
        [hashtable]$Setting,
        [string[]]$Allowed,
        [string]$Kind
    )

    foreach ($name in $Setting.get_Keys()) {
        if ($name -notin $Allowed) { throw "'$name' is not a $Kind setting. The $Kind settings are: $($Allowed -join ', ')" }
    }
}
