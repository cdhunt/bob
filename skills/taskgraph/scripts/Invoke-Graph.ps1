#Requires -Version 7.6

<#
.SYNOPSIS
    Runs a file of bob tasks and writes a short report, for AI agents and other callers without a terminal.
.DESCRIPTION
    The graph file contains Task and Run statements, without TaskGraph around them. It can start with a param block.
    The tasks can use its parameters as $using:Name.

    The exit code is 0 if the graph succeeded, 1 if a task failed, and 2 if the graph is not valid and nothing ran.
    The complete log and output of each task are saved in the directory that the report names.
.PARAMETER Graph
    The path of the graph file, or - to read the graph from standard input.
.PARAMETER Argument
    Names of tasks to run, with the tasks they need, and parameters as Name=Value. The default is all tasks.
.PARAMETER Plan
    Checks the graph and shows its tasks and dependencies, but runs nothing.
.PARAMETER ProjectRoot
    The default is the current directory.
.PARAMETER ThrottleLimit
    The highest number of tasks to run at the same time. The default is the number of processors.
.PARAMETER Live
    Also writes each log line as it comes, for a run in the background.
.EXAMPLE
    pwsh -NoProfile -File Invoke-Graph.ps1 ci.graph.ps1 -Plan
.EXAMPLE
    pwsh -NoProfile -File Invoke-Graph.ps1 ci.graph.ps1 Pack Configuration=Release
#>
[CmdletBinding(PositionalBinding = $false)]
param (
    [Parameter(Position = 0)]
    [string] $Graph,

    [Parameter(Position = 1, ValueFromRemainingArguments)]
    [string[]] $Argument,

    [switch] $Plan,

    [string] $ProjectRoot = (Get-Location -PSProvider FileSystem).ProviderPath,

    [ValidateRange(1, 1000)]
    [int] $ThrottleLimit = [Environment]::ProcessorCount,

    [switch] $Live
)

$ErrorActionPreference = 'Stop'

# Defines a task that runs commands in the project directory. Everything they print goes to the log, also when they
# fail, and is the output of the task as text.
function Run {
    param (
        [Parameter(Mandatory, Position = 0)] [string] $Name,
        [Parameter(Mandatory, Position = 1)] [scriptblock] $ScriptBlock,
        [string[]] $DependsOn,
        [scriptblock] $If
    )

    # The empty lines and the file name keep the line numbers of errors right
    $extent = $ScriptBlock.Ast.Extent
    # A block from [scriptblock]::Create() has no braces
    $block = $ScriptBlock.Ast.Parent ? $extent.Text : "{$($extent.Text)`n}"
    $text = "`n" * ($extent.StartLineNumber - 1) +
        "`$null = Set-Location -LiteralPath `$ProjectRoot; . $block | Out-String -Stream -Width 200 | ForEach-Object { Write-Host `$_; `$_ }"
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($text, $extent.File, [ref]$null, [ref]$errors)
    if ($errors) { throw "Run '$Name' on line $($extent.StartLineNumber): $($errors[0].Message)" }

    $PSBoundParameters.ScriptBlock = $ast.GetScriptBlock()
    New-GraphTask @PSBoundParameters
}

# Returns the values of the parameters of the graph file: the given ones, converted, and the defaults of the others
function Get-GraphParameter([string]$Path, [hashtable]$Given) {
    $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$errors)
    if ($errors) { throw "Line $($errors[0].Extent.StartLineNumber): $($errors[0].Message)" }

    $declared = @{}
    foreach ($parameter in $ast.ParamBlock.Parameters) { $declared[$parameter.Name.VariablePath.UserPath] = $parameter.StaticType }
    foreach ($name in $declared.Keys) {
        # The same names are reserved for tasks and parameters, but bob checks parameters only when it runs the graph
        try { $null = New-GraphTask $name { } }
        catch { throw "$($_.Exception.Message)" -replace ' task name', ' parameter name' }
    }
    foreach ($name in @($Given.Keys)) {
        if (!$declared.ContainsKey($name)) {
            throw "The graph has no parameter '$name'. Its parameters are: $(($declared.Keys | Sort-Object) -join ', ')"
        }
        if ($declared[$name] -in [securestring], [pscredential]) {
            throw "The parameter '$name' is a secret, so it cannot be on the command line. Give it a default value that reads it, such as from an environment variable."
        }
        if ($declared[$name] -in [bool], [switch]) { $Given[$name] = [bool]::Parse($Given[$name]) }
    }
    if (!$declared.Count) { return @{} }

    $values = $declared.Keys | ForEach-Object { "'$_' = `${$_}" }
    & ([scriptblock]::Create("$($ast.ParamBlock.Extent.Text)`n@{ $($values -join '; ') }")) @Given
}

function Get-PlainLine($Text) { @("$Text" -replace '\x1b\[[0-9;?]*[A-Za-z]' -split '\r?\n') }

# Returns the output of a task as lines of text, without secrets. bob has already removed them from the log.
function Get-OutputLine($Output, $Result) {
    if ($null -eq $Output) { return }
    $text = foreach ($item in $Output) {
        if ($item -is [System.IO.FileSystemInfo]) { $item.FullName }
        elseif ($item -is [string] -or $item -is [ValueType]) { "$item" }
        else { ($item | Out-String -Width 200).Trim() }
    }
    Get-PlainLine (Hide-TaskSecret -Result $Result -Text ($text -join "`n").TrimEnd())
}

# Shortens long lines, and leaves out lines in the middle
function Write-Excerpt([string[]]$Line, [int]$First, [int]$Last) {
    $cut = $Line.Count - $First - $Last
    if ($cut -gt 0) { $Line = @($Line | Select-Object -First $First) + "... $cut more lines ..." + @($Line | Select-Object -Last $Last) }
    foreach ($item in $Line) { '    ' + ($item.Length -gt 300 ? $item.Substring(0, 300) + '...' : $item) }
}

try {
    if (!$Graph) { throw 'Give the path of a graph file, or - to read the graph from standard input.' }
    if (!(Get-Module bob -ListAvailable | Where-Object Version -GE '1.2')) {
        throw 'The module bob 1.2 or later is not installed. Install it with: Install-PSResource bob -Repository PSGallery'
    }
    Import-Module bob -MinimumVersion 1.2

    $id = '{0:yyyyMMdd-HHmmss}-{1}' -f (Get-Date), [guid]::NewGuid().ToString('n').Substring(0, 6)
    $report = [System.IO.Path]::Combine([System.IO.Path]::GetTempPath(), 'bob-runs', $id)
    if ($Graph -eq '-') {
        $file = Join-Path $report 'graph.ps1'
        $null = New-Item $report -ItemType Directory -Force
        [System.IO.File]::WriteAllText($file, [Console]::In.ReadToEnd())
    }
    else { $file = (Resolve-Path -LiteralPath $Graph).ProviderPath }

    $given = @{}
    $target = foreach ($item in $Argument) {
        $name, $value = $item -split '=', 2
        if ($null -eq $value) { $name } else { $given[$name] = $value }
    }
    $values = Get-GraphParameter -Path $file -Given $given

    $taskGraph = New-TaskGraph -ProjectRoot $ProjectRoot { & $file @values }
    $tasks = $taskGraph.Tasks

    # bob checks the names only when it runs the graph
    $problems = @(
        foreach ($name in $target) { if (!$tasks.Contains($name)) { "There is no task '$name'. The tasks are: $($tasks.Keys -join ', ')" } }
        foreach ($name in $values.Keys) { if ($tasks.Contains($name)) { "'$name' is the name of both a task and a parameter." } }
        foreach ($task in $tasks.get_Values()) {
            foreach ($use in $task.References) {
                if ($use.Isolated -or $tasks.Contains($use.Name) -or $values.ContainsKey($use.Name)) { continue }
                "Task '$($task.Name)' uses `$using:$($use.Name) on line $($use.Line), but there is no task or parameter with that name."
            }
        }
    )
    if ($problems) { throw ($problems -join "`n") }

    if ($Plan) {
        "VALID $($tasks.Count) tasks. Nothing was run."
        foreach ($task in $tasks.get_Values()) {
            "  $($task.Name)" + ($task.DependsOn ? " <- $($task.DependsOn -join ', ')" : '') + ($task.Condition ? ' [conditional]' : '')
        }
        exit 0
    }

    $run = @{ Parameter = $values; ThrottleLimit = $ThrottleLimit; Progress = $Live ? 'Plain' : 'None' }
    if ($target) { $run.Target = $target }
    $result = $taskGraph | Invoke-TaskGraph @run -ErrorAction SilentlyContinue -ErrorVariable failures
    if (!$result) { throw $failures[0] }
}
catch {
    "INVALID $($_.Exception.Message)"
    'Nothing was run.'
    exit 2
}

$null = New-Item $report -ItemType Directory -Force
$results = @($result.Tasks.get_Values())
$count = @{ Succeeded = 0; Failed = 0; Skipped = 0 }
foreach ($item in $results) { $count["$($item.Status)"]++ }
'{0} {1} succeeded, {2} failed, {3} skipped in {4:0.0}s' -f ($result.Success ? 'SUCCEEDED' : 'FAILED'),
    $count.Succeeded, $count.Failed, $count.Skipped, $result.Duration.TotalSeconds

foreach ($item in $results) {
    $log = @($item.Log | ForEach-Object { Get-PlainLine $_ })
    $output = @(Get-OutputLine $item.Output $result)
    if ($log) { $log | Set-Content (Join-Path $report "$($item.Name).log") }
    if ($output) { $output | Set-Content (Join-Path $report "$($item.Name).out") }

    $time = '{0:0.0}s' -f $item.Duration.TotalSeconds
    switch ($item.Status) {
        'Succeeded' {
            "OK   $($item.Name) $time"
            if ($output) { Write-Excerpt $output -First 5 -Last 10 }
        }
        'Skipped' { "SKIP $($item.Name): $($item.SkipReason)" }
        'Failed' {
            $message = $failures | Where-Object TargetObject -EQ $item.Name | Select-Object -First 1
            "FAIL $($item.Name) ${time}: $((Get-PlainLine $message) -join "`n    ")"
            if ($log) { Write-Excerpt $log -First 5 -Last 40 }
        }
    }
}
"Complete logs (.log) and outputs (.out): $report"
exit ($result.Success ? 0 : 1)
