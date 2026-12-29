# Task and parameter names become variables in the runspace of a task, so they must not replace built-in ones.
# They are also keys of dictionaries, where a key such as Count would hide the property: $result.Tasks.Count
function Assert-TaskName {
    param (
        [string]$Name,
        [string]$Kind = 'task'
    )

    if ($Name -notmatch '^[A-Za-z_][A-Za-z0-9_]*$') {
        throw "'$Name' is not a valid $Kind name. Use letters, digits and underscores, and do not start with a digit."
    }

    if (!$script:ReservedNames) {
        $script:ReservedNames = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $names = @(
            '_', 'args', 'ConsoleFileName', 'EnabledExperimentalFeatures', 'Error', 'Event', 'EventArgs', 'EventSubscriber',
            'ExecutionContext', 'false', 'foreach', 'HOME', 'Host', 'input', 'IsCoreCLR', 'IsLinux', 'IsMacOS', 'IsWindows',
            'LASTEXITCODE', 'Matches', 'MyInvocation', 'NestedPromptLevel', 'null', 'PID', 'PROFILE', 'PSBoundParameters',
            'PSCmdlet', 'PSCommandPath', 'PSCulture', 'PSDebugContext', 'PSEdition', 'PSHOME', 'PSItem', 'PSScriptRoot',
            'PSSenderInfo', 'PSStyle', 'PSUICulture', 'PSVersionTable', 'PWD', 'Sender', 'ShellId', 'StackTrace', 'switch',
            'this', 'true', 'ProjectRoot', 'BobContext', 'BobCompleted', 'BobCondition',
            'Count', 'Keys', 'Values', 'IsReadOnly', 'IsFixedSize', 'IsSynchronized', 'SyncRoot'
        ) + [initialsessionstate]::CreateDefault2().Variables.Name
        foreach ($item in $names) { $null = $script:ReservedNames.Add($item) }
    }

    if ($script:ReservedNames.Contains($Name)) {
        throw "'$Name' cannot be a $Kind name because PowerShell or bob already uses that name."
    }
}
