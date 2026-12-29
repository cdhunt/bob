# Plain mode: writes log lines, or the status of the task if there are none.
function Write-ProgressEvent {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '')]
    param (
        [pscustomobject]$Display,
        [pscustomobject]$Run,
        [string[]]$Line
    )

    if ($Display.Mode -ne 'Plain') { return }

    $prefix = "#$($Run.Number) [$($Run.Task.Name)]"
    if ($Line) {
        foreach ($item in $Line) { Write-Host "$prefix $item" }
        return
    }

    $seconds = '{0:0.0}s' -f $Run.Result.Duration.TotalSeconds
    switch ($Run.Result.Status) {
        'Running' { Write-Host "$prefix START" }
        'Succeeded' { Write-Host "$prefix DONE $seconds" }
        'Failed' { Write-Host "$prefix FAILED ${seconds}: $($Run.Result.ErrorRecord.Exception.Message)" }
        'Skipped' { Write-Host "$prefix SKIPPED: $($Run.Result.SkipReason)" }
    }
}
