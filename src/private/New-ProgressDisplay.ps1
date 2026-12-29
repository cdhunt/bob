function New-ProgressDisplay {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
    param ([string]$Mode)

    if ($Mode -eq 'Auto') {
        $interactive = $Host.UI.SupportsVirtualTerminal -and ![Console]::IsOutputRedirected -and !$env:CI
        $Mode = $interactive ? 'Tty' : 'Plain'
    }
    [pscustomobject]@{ Mode = $Mode; Height = 0 }
}
