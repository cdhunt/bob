<#
.SYNOPSIS
    Runs a task graph, with independent tasks in parallel.
.DESCRIPTION
    Starts each task as soon as the tasks it depends on have succeeded. When a task fails, running tasks finish,
    but no more tasks start.

    A task whose condition (-If) is false is skipped, together with the tasks that depend on it. The other tasks still
    run, and the graph can still succeed. The SkipReason property of a task result tells why the task was skipped.

    Each task starts in its own temporary directory. The directories are deleted when the graph ends, so a task
    must copy the files that you want to keep to the project with Export-TaskItem.

    SecureString and PSCredential objects in the parameters or in the output of a task are secrets. If their text
    appears in a log or an error, it is replaced with ***. The output of tasks does not change: use Hide-TaskSecret
    before you print or save it.

    The command returns the result first and then writes an error for each task that failed. To stop a script when
    a task fails, use -ErrorAction Stop.
.PARAMETER Graph
    A graph from New-TaskGraph.
.PARAMETER Target
    Runs only these tasks and the tasks they depend on. The default is all tasks.
.PARAMETER Parameter
    Values that tasks can use like the output of a task: @{ Configuration = 'Release' } sets $using:Configuration.
    Pass secrets as SecureString or PSCredential objects.
.PARAMETER ThrottleLimit
    The highest number of tasks to run at the same time. The default is the number of processors.
.PARAMETER Progress
    Tty redraws a live view, Plain writes a line for each event, and None shows nothing. Auto uses Tty in an
    interactive terminal, and Plain when the output is redirected or the CI environment variable is set.
.PARAMETER KeepWorkspace
    Keeps the temporary directories of the tasks. The Workspace property of the result has their location.
.EXAMPLE
    $result = $graph | Invoke-TaskGraph -Target Pack
    $result.Tasks.Pack.Output
.EXAMPLE
    $graph | Invoke-TaskGraph -Parameter @{ Configuration = 'Release' } -ErrorAction Stop
.EXAMPLE
    $graph | Invoke-TaskGraph -Parameter @{ ApiKey = Read-Host 'API key' -AsSecureString }

    Tasks get $using:ApiKey as a SecureString.
.INPUTS
    TaskGraph
.OUTPUTS
    TaskGraphResult
#>
function Invoke-TaskGraph {
    [CmdletBinding()]
    [OutputType('TaskGraphResult')]
    param (
        [Parameter(Mandatory, Position = 0, ValueFromPipeline)]
        [TaskGraph]
        $Graph,

        [ValidateNotNullOrEmpty()]
        [string[]]
        $Target,

        [ValidateNotNull()]
        [hashtable]
        $Parameter = @{},

        [ValidateRange(1, [int]::MaxValue)]
        [int]
        $ThrottleLimit = [Environment]::ProcessorCount,

        [ValidateSet('Auto', 'Tty', 'Plain', 'None')]
        [string]
        $Progress = 'Auto',

        [switch]
        $KeepWorkspace
    )

    process {
        $tasks = @(Select-GraphTask -Graph $Graph -Target $Target)
        Assert-TaskReference -Task $tasks -Graph $Graph -Parameter $Parameter

        $workspace = [System.IO.Path]::Combine([System.IO.Path]::GetTempPath(), 'bob', [guid]::NewGuid().ToString('n').Substring(0, 12))

        # The destination files of exports, to stop two tasks from writing the same file
        $pathComparer = $IsLinux ? [StringComparer]::Ordinal : [StringComparer]::OrdinalIgnoreCase
        $exports = [System.Collections.Concurrent.ConcurrentDictionary[string, string]]::new($pathComparer)

        # Grows when a task returns a secret
        $secrets = [System.Collections.Generic.List[object]]::new()
        foreach ($item in Find-Secret -Value $Parameter) { $secrets.Add($item) }

        $results = [ordered]@{}
        $runs = [ordered]@{}
        foreach ($task in $tasks) {
            $result = [TaskResult]::new()
            $result.Name = $task.Name
            $results[$task.Name] = $result
            $runs[$task.Name] = [pscustomobject]@{
                Number     = $runs.Count + 1
                Task       = $task
                Result     = $result
                Watch      = [System.Diagnostics.Stopwatch]::new()
                PowerShell = $null
                Handle     = $null
                LogCursor  = @{}
            }
        }

        $display = New-ProgressDisplay -Mode $Progress
        $watch = [System.Diagnostics.Stopwatch]::StartNew()
        $failed = $false

        try {
            $null = New-Item -Path $workspace -ItemType Directory -Force -ErrorAction Stop
            while ($true) {
                foreach ($run in $runs.Values) {
                    if ($failed) { break }
                    if (@($runs.Values.Where{ $_.Result.Status -eq 'Running' }).Count -ge $ThrottleLimit) { break }
                    if ($run.Result.Status -ne 'Pending') { continue }
                    if ($run.Task.DependsOn.Where{ $results[$_].Status -ne 'Succeeded' }) { continue }

                    $values = @{}
                    foreach ($name in $run.Task.References.Name) {
                        if ($results.Contains($name)) { $values[$name] = $results[$name].Output }
                        elseif ($Parameter.ContainsKey($name)) { $values[$name] = $Parameter[$name] }
                    }
                    $start = @{
                        Run               = $run
                        Value             = $values
                        ProjectRoot       = $Graph.ProjectRoot
                        Directory         = Join-Path $workspace $run.Task.Name
                        Export            = $exports
                        VerbosePreference = $VerbosePreference
                    }
                    Start-GraphTask @start
                    Write-ProgressEvent -Display $display -Run $run
                }

                $running = @($runs.Values.Where{ $_.Result.Status -eq 'Running' })
                if ($running.Count -eq 0) { break }

                # Wakes up early when a task ends. WaitAny accepts 64 handles at most.
                $handles = [System.Threading.WaitHandle[]]@($running.Handle.AsyncWaitHandle | Select-Object -First 64)
                $null = [System.Threading.WaitHandle]::WaitAny($handles, 100)

                foreach ($run in $running) {
                    # Check this before reading the log, so that the last lines are not missed
                    $completed = $run.Handle.IsCompleted
                    $lines = @(Receive-TaskLog -Run $run -Secret $secrets)
                    if ($lines) { Write-ProgressEvent -Display $display -Run $run -Line $lines }
                    if ($completed) {
                        $known = $secrets.Count
                        Complete-GraphTask -Run $run -Secret $secrets
                        if ($secrets.Count -gt $known) {
                            # The task may have written the secret to its log before it returned it
                            $secretText = @(Get-SecretText -Secret $secrets.GetRange($known, $secrets.Count - $known))
                            foreach ($item in $results.Values) {
                                $log = $item.Log
                                for ($i = 0; $i -lt $log.Count; $i++) { $log[$i] = Hide-SecretText -Text $log[$i] -SecretText $secretText }
                            }
                            $secretText = $null
                        }
                        if ($run.Result.Status -eq 'Failed') { $failed = $true }
                        Write-ProgressEvent -Display $display -Run $run
                        if ($run.Result.Status -eq 'Skipped') {
                            foreach ($dependent in Skip-DependentTask -Runs $runs -Name $run.Task.Name) {
                                Write-ProgressEvent -Display $display -Run $dependent
                            }
                        }
                    }
                }
                Write-ProgressFrame -Display $display -Run $runs.Values -Elapsed $watch.Elapsed
            }

            foreach ($run in $runs.Values.Where{ $_.Result.Status -eq 'Pending' }) {
                $run.Result.Status = 'Skipped'
                $run.Result.SkipReason = 'a task failed'
                Write-ProgressEvent -Display $display -Run $run
            }
            Write-ProgressFrame -Display $display -Run $runs.Values -Elapsed $watch.Elapsed -Final
        }
        finally {
            # Tasks are only still running here after Ctrl+C or an unexpected error
            Stop-GraphTask -Run $runs.Values
            if (!$KeepWorkspace) { Remove-Workspace -Path $workspace }
        }

        $graphResult = [TaskGraphResult]::new()
        $graphResult.Success = !$failed
        $graphResult.Duration = $watch.Elapsed
        $graphResult.Tasks = $results
        $graphResult.Secrets = $secrets
        if ($KeepWorkspace) { $graphResult.Workspace = $workspace }
        $graphResult

        foreach ($result in $results.Values.Where{ $_.Status -eq 'Failed' }) {
            $record = $result.ErrorRecord
            $location = Get-TaskErrorLocation -Task $Graph.Tasks[$result.Name] -ErrorRecord $record
            $message = "Task '$($result.Name)' failed${location}: $($record.Exception.Message)"
            $PSCmdlet.WriteError([System.Management.Automation.ErrorRecord]::new(
                    [System.InvalidOperationException]::new($message, $record.Exception),
                    'TaskFailed', 'OperationStopped', $result.Name))
        }
    }
}
