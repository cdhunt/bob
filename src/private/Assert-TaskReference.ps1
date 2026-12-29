# Reports every $using: name that is neither a task nor a parameter, before anything runs.
function Assert-TaskReference {
    param (
        [GraphTask[]]$Task,
        [TaskGraph]$Graph,
        [hashtable]$Parameter
    )

    foreach ($name in $Parameter.get_Keys()) {
        Assert-TaskName -Name $name -Kind 'parameter'
        if ($Graph.Tasks.Contains($name)) { throw "'$name' is the name of both a task and a parameter." }
    }

    $problems = foreach ($item in $Task) {
        foreach ($reference in $item.References) {
            if ($reference.Isolated -or $Graph.Tasks.Contains($reference.Name) -or $Parameter.ContainsKey($reference.Name)) { continue }
            "Task '$($item.Name)' uses `$using:$($reference.Name) on line $($reference.Line), but there is no task or parameter with that name."
        }
    }
    if ($problems) { throw ($problems -join [Environment]::NewLine) }
}
