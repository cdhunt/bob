# The path of the commands that the tasks use. Each task imports them into its own runspace.
$script:TaskModule = [System.IO.Path]::Combine($PSScriptRoot, 'internal', 'BuildTasks.psm1')

# The build adds the lines that load the functions
