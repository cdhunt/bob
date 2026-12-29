# Tty mode: replaces the last frame with the current one.
function Write-ProgressFrame {
    param (
        [pscustomobject]$Display,
        [object[]]$Run,
        [timespan]$Elapsed,
        [switch]$Final
    )

    if ($Display.Mode -ne 'Tty') { return }

    # A redirected console has no window size
    $width = 80; $height = 25
    try { $width = [Math]::Max([Console]::WindowWidth, 20); $height = [Math]::Max([Console]::WindowHeight, 5) } catch { $null = $_ }

    # The last frame stays on the screen, so it does not have to fit
    $limit = $Final ? [int]::MaxValue : $height - 1
    $lines = @(Format-ProgressFrame -Run $Run -Elapsed $Elapsed -Width ($width - 1) -Height $limit -Final:$Final)

    $esc = [char]27
    $up = $Display.Height ? "$esc[$($Display.Height)A" : ''
    [Console]::Write("$up`r$esc[J" + ($lines -join "`n") + "`n")
    $Display.Height = $lines.Count
}

# Returns the lines of a frame. No line is wider than Width, because a wrapped line would break the next redraw.
function Format-ProgressFrame {
    param (
        [object[]]$Run,
        [timespan]$Elapsed,
        [int]$Width,
        [int]$Height,
        [switch]$Final
    )

    $cut = {
        param ($Text)
        # Color codes, tabs and carriage returns of a log line would move the cursor
        $clean = [System.Management.Automation.Internal.StringDecorated]::new($Text).ToString('PlainText') -replace '[\x00-\x1f\x7f]', ' '
        $clean.Length -gt $Width ? $clean.Substring(0, $Width) : $clean
    }

    $style = @{
        Pending   = @{ Mark = ' '; Color = $PSStyle.Dim }
        Running   = @{ Mark = '>'; Color = $PSStyle.Foreground.Yellow }
        Succeeded = @{ Mark = '+'; Color = $PSStyle.Foreground.Green }
        Failed    = @{ Mark = 'x'; Color = $PSStyle.Foreground.Red }
        Skipped   = @{ Mark = '-'; Color = $PSStyle.Dim }
    }

    $done = @($Run.Where{ $_.Result.Status -eq 'Succeeded' }).Count
    $skipped = @($Run.Where{ $_.Result.Status -eq 'Skipped' }).Count
    $note = $skipped ? ", $skipped skipped" : ''
    & $cut ('[{0}/{1}{2}] {3:0.0}s' -f $done, $Run.Count, $note, $Elapsed.TotalSeconds)
    $room = $Height - 1

    # When there are too many tasks, show the running ones first, then the latest to end
    $visible = $Run
    if ($Run.Count -gt $room) {
        $order = @{ Running = 0; Failed = 1; Succeeded = 2; Pending = 3; Skipped = 4 }
        $visible = @($Run | Sort-Object { $order["$($_.Result.Status)"] }, { - $_.Number } |
                Select-Object -First $room | Sort-Object Number)
    }
    $room -= $visible.Count

    foreach ($item in $visible) {
        $status = "$($item.Result.Status)"
        $time = $item.Watch.Elapsed.Ticks ? ' {0:0.0}s' -f $item.Watch.Elapsed.TotalSeconds : ''
        if ($status -eq 'Skipped') { $time = " ($($item.Result.SkipReason))" }
        $color = $style[$status]
        $color.Color + (& $cut " $($color.Mark) $($item.Task.Name)$time") + $PSStyle.Reset

        # A failed task keeps its whole log in the last frame
        $tail = if ($Final) { $status -eq 'Failed' ? $item.Result.Log.Count : 0 }
        elseif ($status -eq 'Running') { [Math]::Min(3, $room) }
        else { 0 }
        if ($tail -gt 0) {
            $log = @($item.Result.Log | Select-Object -Last $tail)
            $room -= $log.Count
            foreach ($line in $log) { $PSStyle.Dim + (& $cut "     $line") + $PSStyle.Reset }
        }
    }
}
