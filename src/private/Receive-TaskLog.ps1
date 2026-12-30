# Returns the log lines that a task has written since the last call, and adds them to its result.
# Secrets are replaced before anything else sees the text.
# The streams are read one after another, so lines of different streams can change places.
function Receive-TaskLog {
    param (
        [pscustomobject]$Run,
        [object[]]$Secret
    )

    $secretText = $null

    $prefixes = [ordered]@{ Verbose = 'VERBOSE: '; Debug = 'DEBUG: '; Information = ''; Warning = 'WARNING: '; Error = 'ERROR: ' }
    foreach ($name in $prefixes.Keys) {
        $stream = $Run.PowerShell.Streams.$name
        $count = $stream.Count
        for ($i = [int]$Run.LogCursor[$name]; $i -lt $count; $i++) {
            # Error output of a native command is not necessarily an error
            $prefix = $name -eq 'Error' -and $stream[$i].FullyQualifiedErrorId -like 'NativeCommandError*' ? '' : $prefixes[$name]
            $secretText ??= @(Get-SecretText -Secret $Secret)
            $text = Hide-SecretText -Text "$($stream[$i])" -SecretText $secretText
            foreach ($line in $text.TrimEnd() -split '\r?\n') {
                $Run.Result.Log.Add($prefix + $line)
                $prefix + $line
            }
        }
        $Run.LogCursor[$name] = $count
    }
}
