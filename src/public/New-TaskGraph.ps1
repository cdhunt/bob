<#
.SYNOPSIS
    Creates a graph of tasks that depend on each other.
.DESCRIPTION
    Runs a script block that defines tasks with New-GraphTask, or its alias Task. A task that uses the output of
    another task, such as $using:Compile, depends on that task. So does a task that names it with -DependsOn. The order of the definitions does not matter.

    Nothing runs until you pass the graph to Invoke-TaskGraph.
.PARAMETER ScriptBlock
    The task definitions. You can use loops and conditions around them.
.PARAMETER ProjectRoot
    The directory that Import-TaskItem copies from and Export-TaskItem copies to. The default is the current
    location.
.EXAMPLE
    $graph = TaskGraph {
        Task Version { '1.2.3' }
        Task Tag { "v$using:Version" }
    }
    $graph | Invoke-TaskGraph
.OUTPUTS
    TaskGraph
#>
function New-TaskGraph {
    [CmdletBinding()]
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    [Alias('TaskGraph')]
    [OutputType('TaskGraph')]
    param (
        [Parameter(Mandatory, Position = 0)]
        [scriptblock]
        $ScriptBlock,

        [ValidateNotNullOrEmpty()]
        [string]
        $ProjectRoot = (Get-Location -PSProvider FileSystem).ProviderPath
    )

    $root = Get-Item -LiteralPath $ProjectRoot -Force -ErrorAction Stop
    if ($root -isnot [System.IO.DirectoryInfo]) { throw "The project root '$ProjectRoot' is not a directory." }

    $tasks = [ordered]@{}
    foreach ($item in & $ScriptBlock) {
        if ($item -isnot [GraphTask]) {
            throw "A task graph can only contain tasks, but the script block also returned '$item'."
        }
        if ($tasks.Contains($item.Name)) { throw "The task graph has more than one task named '$($item.Name)'." }
        $tasks[$item.Name] = $item
    }
    if ($tasks.Count -eq 0) { throw 'The task graph has no tasks.' }

    foreach ($task in $tasks.Values) {
        foreach ($name in $task.ExplicitDependencies) {
            if (!$tasks.Contains($name)) { throw "Task '$($task.Name)' depends on '$name', but there is no task with that name." }
        }

        # Use the name as the other task defines it, not as this one refers to it
        $task.DependsOn = @(@($task.References.Name) + $task.ExplicitDependencies |
                Where-Object { $_ -and $tasks.Contains($_) } |
                ForEach-Object { $tasks[$_].Name } |
                Select-Object -Unique)
    }

    $cycle = Find-TaskCycle -Tasks $tasks
    if ($cycle) { throw "The task graph has a circular dependency: $($cycle -join ' -> ')" }

    $graph = [TaskGraph]::new()
    $graph.ProjectRoot = $root.FullName
    $graph.Tasks = $tasks
    $graph
}
