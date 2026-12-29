<#
.SYNOPSIS
    Defines one task of a task graph.
.DESCRIPTION
    Use this command, or its alias Task, inside the script block of New-TaskGraph.

    To use the output of another task, write $using: and the name of that task. The reference also makes this
    task wait for the other one.

    A task runs in its own runspace. It cannot see variables or functions of your session.
.PARAMETER Name
    The name of the task. Use letters, digits and underscores, so that $using:Name works.
.PARAMETER ScriptBlock
    The code to run. Everything it writes to the output stream becomes the output of the task.
.PARAMETER DependsOn
    The names of tasks that must succeed before this one starts. Use it for tasks whose output you do not need. A task
    that you refer to with $using: is already a dependency.
.PARAMETER If
    A condition to check when the task is about to start. If it returns a false value, such as $false, $null, 0 or an
    empty string, the task is skipped, and so are the tasks that depend on it. A skipped task is not a failure.

    The condition can use $using: like the task itself. It runs after all dependencies of the task have finished, in
    the runspace and directory of the task.
.EXAMPLE
    TaskGraph {
        Task Version { '1.2.3' }
        Task Tag { "v$using:Version" }
    }

    Tag depends on Version because it uses its output.
.EXAMPLE
    TaskGraph {
        Task Branch { git branch --show-current }
        Task Deploy -If { $using:Branch -eq 'main' } { ./deploy.ps1 }
    }

    Deploy runs only if the output of Branch is main.
.EXAMPLE
    TaskGraph {
        Task Lint { ./lint.ps1 }
        Task Test { ./test.ps1 }
        Task Publish -DependsOn Lint, Test { ./publish.ps1 }
    }

    Publish waits for Lint and Test, which run at the same time.
.OUTPUTS
    GraphTask
#>
function New-GraphTask {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [Alias('Task')]
    [OutputType('GraphTask')]
    param (
        [Parameter(Mandatory, Position = 0)]
        [string]
        $Name,

        [Parameter(Mandatory, Position = 1)]
        [scriptblock]
        $ScriptBlock,

        [ValidateNotNullOrEmpty()]
        [string[]]
        $DependsOn,

        [ValidateNotNull()]
        [scriptblock]
        $If
    )

    Assert-TaskName -Name $Name

    $task = [GraphTask]::new()
    $task.Name = $Name
    $task.ScriptBlock = $ScriptBlock
    $task.Condition = $If
    if ($DependsOn) { $task.ExplicitDependencies = $DependsOn }
    $task.References = @(
        if ($If) { Get-UsingReference -ScriptBlock $If }
        Get-UsingReference -ScriptBlock $ScriptBlock
    )
    $task
}
