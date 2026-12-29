# Returns the target tasks and everything they depend on, in the order of their definition.
function Select-GraphTask {
    param (
        [TaskGraph]$Graph,
        [string[]]$Target
    )

    if (!$Target) { return $Graph.Tasks.Values }

    $selected = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $queue = [System.Collections.Generic.Queue[string]]::new()
    foreach ($name in $Target) {
        if (!$Graph.Tasks.Contains($name)) {
            throw "The task graph has no task named '$name'. Its tasks are: $($Graph.Tasks.Keys -join ', ')"
        }
        $queue.Enqueue($name)
    }
    while ($queue.Count) {
        $name = $queue.Dequeue()
        if ($selected.Add($name)) {
            foreach ($dependency in $Graph.Tasks[$name].DependsOn) { $queue.Enqueue($dependency) }
        }
    }
    $Graph.Tasks.Values.Where{ $selected.Contains($_.Name) }
}
