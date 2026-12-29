# Skips every task that depends on a skipped task, directly or through other tasks. Returns their runs.
function Skip-DependentTask {
    param (
        [System.Collections.Specialized.OrderedDictionary]$Runs,
        [string]$Name
    )

    $queue = [System.Collections.Generic.Queue[string]]::new()
    $queue.Enqueue($Name)
    while ($queue.Count) {
        $skipped = $queue.Dequeue()
        foreach ($run in $Runs.Values.Where{ $_.Result.Status -eq 'Pending' -and $_.Task.DependsOn -contains $skipped }) {
            $run.Result.Status = 'Skipped'
            $run.Result.SkipReason = "$skipped was skipped"
            $queue.Enqueue($run.Task.Name)
            $run
        }
    }
}
