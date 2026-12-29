# Starts a task in a new runspace, in its own directory.
function Start-GraphTask {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    param (
        [pscustomobject]$Run,
        [hashtable]$Value,
        [string]$ProjectRoot,
        [string]$Directory,
        [System.Collections.Concurrent.ConcurrentDictionary[string, string]]$Export,
        [System.Management.Automation.ActionPreference]$VerbosePreference
    )

    if (!$script:TaskFunctions) {
        $file = Join-Path $PSScriptRoot '..' 'internal' 'TaskCommands.ps1'
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $file).ProviderPath, [ref]$null, [ref]$null)
        $script:TaskFunctions = $ast.EndBlock.Statements.Where{ $_ -is [System.Management.Automation.Language.FunctionDefinitionAst] }
    }

    $null = New-Item -Path $Directory -ItemType Directory -Force -ErrorAction Stop

    $state = [initialsessionstate]::CreateDefault2()
    foreach ($function in $script:TaskFunctions) {
        # The text between the braces of the function
        $body = $function.Body.Extent.Text
        $body = $body.Substring(1, $body.Length - 2)
        $state.Commands.Add([System.Management.Automation.Runspaces.SessionStateFunctionEntry]::new($function.Name, $body))
    }

    $context = @{ Task = $Run.Task.Name; ProjectRoot = $ProjectRoot; Directory = $Directory; Export = $Export }
    $variables = @{ ProjectRoot = $ProjectRoot; BobContext = $context } + $Value
    foreach ($name in $variables.Keys) {
        $state.Variables.Add([System.Management.Automation.Runspaces.SessionStateVariableEntry]::new(
                $name, $variables[$name], '', [System.Management.Automation.ScopedItemOptions]::ReadOnly))
    }

    $runspace = [runspacefactory]::CreateRunspace($state)
    $Run.PowerShell = [powershell]::Create()
    $Run.PowerShell.Runspace = $runspace
    $runspace.Open()
    $runspace.SessionStateProxy.SetVariable('ErrorActionPreference', 'Stop')
    $runspace.SessionStateProxy.SetVariable('PSNativeCommandUseErrorActionPreference', $true)
    $runspace.SessionStateProxy.SetVariable('VerbosePreference', $VerbosePreference)
    $null = $runspace.SessionStateProxy.Path.SetLocation([WildcardPattern]::Escape($Directory))

    $null = $Run.PowerShell.AddScript((ConvertTo-TaskScript -Task $Run.Task), $false)
    $Run.Result.Status = 'Running'
    $Run.Watch.Start()
    $Run.Handle = $Run.PowerShell.BeginInvoke()
}
