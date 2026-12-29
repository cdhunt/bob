# Stops the tasks that are still running, and waits until they have stopped.
function Stop-GraphTask {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    param ([object[]]$Run)

    $active = @($Run.Where{ $null -ne $_.PowerShell })
    $stopping = foreach ($item in $active) { $item.PowerShell.BeginStop($null, $null) }
    foreach ($handle in $stopping) { $null = $handle.AsyncWaitHandle.WaitOne(10000) }
    foreach ($item in $active) {
        $item.PowerShell.Runspace.Dispose()
        $item.PowerShell.Dispose()
        $item.PowerShell = $null
    }
}
