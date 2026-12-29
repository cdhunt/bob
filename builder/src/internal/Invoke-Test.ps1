# Installs modules and runs tests in the process that this script is started in. It also has to work in Windows
# PowerShell 5.1. ConfigPath is a JSON file with Install, and optionally Path, Output, Environment, ResultPath and FailOnSkip.
param ([string]$ConfigPath)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$config = Get-Content -LiteralPath $ConfigPath -Raw | ConvertFrom-Json

if ($PSVersionTable.PSVersion.Major -lt 6) {
    # Windows PowerShell loses the modules of the user when PowerShell 7 starts it with a changed module path
    $userModules = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'WindowsPowerShell\Modules'
    if (($env:PSModulePath -split ';') -notcontains $userModules) { $env:PSModulePath = "$userModules;$env:PSModulePath" }
}

foreach ($module in $config.Install) {
    $found = Get-Module $module.Name -ListAvailable | Where-Object {
        $_.Version -ge [version]$module.Minimum -and (!$module.Maximum -or $_.Version -le [version]$module.Maximum)
    }
    if ($found) { continue }

    Write-Host "Installing $($module.Name)"
    if (Get-Command Install-PSResource -ErrorAction SilentlyContinue) {
        # Name the repository: PowerShell 7.7 looks in another one first, and reports an error if the module is not there
        $range = if ($module.Maximum) { "[$($module.Minimum),$($module.Maximum)]" } else { "[$($module.Minimum),)" }
        Install-PSResource -Name $module.Name -Version $range -Repository PSGallery -TrustRepository
    }
    else {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $install = @{ Name = $module.Name; MinimumVersion = $module.Minimum; Repository = 'PSGallery'; Scope = 'CurrentUser' }
        if ($module.Maximum) { $install.MaximumVersion = $module.Maximum }
        # Windows has an old Pester with another publisher
        Install-Module @install -Force -SkipPublisherCheck -Confirm:$false
    }
}

if (!$config.Path) { exit 0 }

foreach ($variable in $config.Environment.PSObject.Properties) {
    Set-Item -LiteralPath "env:$($variable.Name)" -Value ([string]$variable.Value).Replace('{Output}', $config.Output)
}
$env:PSModulePath = $config.Output + [System.IO.Path]::PathSeparator + $env:PSModulePath

$pester = $config.Install[0]
Import-Module Pester -MinimumVersion $pester.Minimum -MaximumVersion $pester.Maximum
$settings = New-PesterConfiguration
$settings.Run.Path = [string[]]$config.Path
$settings.Run.PassThru = $true
$settings.Output.Verbosity = 'Detailed'
if ($config.ResultPath) {
    $settings.TestResult.Enabled = $true
    $settings.TestResult.OutputFormat = 'NUnitXml'
    $settings.TestResult.OutputPath = $config.ResultPath
}

$result = Invoke-Pester -Configuration $settings
if ($result.Result -ne 'Passed') { exit 1 }
if ($config.FailOnSkip -and $result.SkippedCount) {
    Write-Host "$($result.SkippedCount) tests were skipped."
    exit 1
}
exit 0
