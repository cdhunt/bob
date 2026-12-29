# A process that a task started can hold a file open for a moment after the task ends.
function Remove-Workspace {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    param ([string]$Path)

    if (!(Test-Path -LiteralPath $Path)) { return }
    foreach ($attempt in 1..5) {
        try {
            Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop
            return
        }
        catch {
            if ($attempt -eq 5) { Write-Warning "Could not delete the task directories in '$Path': $_" }
            else { Start-Sleep -Milliseconds 200 }
        }
    }
}
