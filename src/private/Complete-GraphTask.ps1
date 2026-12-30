# Stores the output or the error of a task that has ended. Adds the secrets in the output to the list.
function Complete-GraphTask {
    param (
        [pscustomobject]$Run,
        [System.Collections.Generic.List[object]]$Secret
    )

    $Run.Watch.Stop()
    $result = $Run.Result
    $result.Duration = $Run.Watch.Elapsed

    # Check the state first. EndInvoke would throw the error of the task, and even a caught exception ends up in
    # the -ErrorVariable of the caller.
    $state = $Run.PowerShell.InvocationStateInfo
    if ($state.State -ne 'Completed') {
        $record = $state.Reason.ErrorRecord ??
            [System.Management.Automation.ErrorRecord]::new($state.Reason, 'TaskStopped', 'OperationStopped', $result.Name)
        $result.ErrorRecord = Hide-ErrorSecret -ErrorRecord $record -Secret $Secret
        $result.Status = 'Failed'
    }
    elseif (!$Run.PowerShell.Runspace.SessionStateProxy.GetVariable('BobCompleted')) {
        $message = "The task called 'exit'. Use 'return' to end a task early, or 'throw' to make it fail."
        $result.ErrorRecord = [System.Management.Automation.ErrorRecord]::new(
            [System.InvalidOperationException]::new($message), 'TaskExit', 'InvalidOperation', $result.Name)
        $result.Status = 'Failed'
    }
    elseif ($Run.PowerShell.Runspace.SessionStateProxy.GetVariable('BobCondition') -eq $false) {
        $result.SkipReason = 'condition is false'
        $result.Status = 'Skipped'
    }
    else {
        $output = @($Run.PowerShell.EndInvoke($Run.Handle))
        # An if statement would unroll an output item that is itself an array
        $result.Output = $output.Count -eq 0 ? $null : ($output.Count -eq 1 ? $output[0] : $output)
        foreach ($item in Find-Secret -Value $result.Output) { $Secret.Add($item) }
        $result.Status = 'Succeeded'
    }

    $Run.PowerShell.Runspace.Dispose()
    $Run.PowerShell.Dispose()
    $Run.PowerShell = $null
}
