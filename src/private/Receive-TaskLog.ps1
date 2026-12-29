# Returns the log lines that a task has written since the last call, and adds them to its result.
# The streams are read one after another, so lines of different streams can change places.
function Receive-TaskLog {
    param ([pscustomobject]$Run)

    $prefixes = [ordered]@{ Verbose = 'VERBOSE: '; Debug = 'DEBUG: '; Information = ''; Warning = 'WARNING: '; Error = 'ERROR: ' }
    foreach ($name in $prefixes.Keys) {
        $stream = $Run.PowerShell.Streams.$name
        $count = $stream.Count
        for ($i = [int]$Run.LogCursor[$name]; $i -lt $count; $i++) {
            # Error output of a native command is not necessarily an error
            $prefix = $name -eq 'Error' -and $stream[$i].FullyQualifiedErrorId -like 'NativeCommandError*' ? '' : $prefixes[$name]
            foreach ($line in "$($stream[$i])".TrimEnd() -split '\r?\n') {
                $Run.Result.Log.Add($prefix + $line)
                $prefix + $line
            }
        }
        $Run.LogCursor[$name] = $count
    }
}
