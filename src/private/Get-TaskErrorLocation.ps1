# Returns ' (build.ps1:12)', the place of an error in the file that defines the task, or an empty string.
function Get-TaskErrorLocation {
    param (
        [GraphTask]$Task,
        [System.Management.Automation.ErrorRecord]$ErrorRecord
    )

    # The innermost frame of the task itself. Errors in functions or other files have more frames above it.
    $frame = [regex]::Match("$($ErrorRecord.ScriptStackTrace)", '<ScriptBlock>, <No file>: line (\d+)')
    if (!$frame.Success) { return '' }
    $line = [int]$frame.Groups[1].Value

    $extent = $Task.ScriptBlock.Ast.Extent
    if ($Task.Condition) {
        $conditionLines = (ConvertTo-TaskBlock -ScriptBlock $Task.Condition).Split("`n").Count
        if ($line -le $conditionLines) { $extent = $Task.Condition.Ast.Extent }
        else { $line -= $conditionLines }
    }

    $line += $extent.StartLineNumber - 1
    if (!$extent.File -or $line -gt $extent.EndLineNumber) { return '' }
    " ($(Split-Path $extent.File -Leaf):$line)"
}
