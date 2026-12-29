# Returns the script to run in the runspace of a task: the condition, if there is one, and then the task.
# Get-TaskErrorLocation relies on the lines: the condition starts on line 1, and the task on the line after it.
function ConvertTo-TaskScript {
    param ([GraphTask]$Task)

    $body = ConvertTo-TaskBlock -ScriptBlock $Task.ScriptBlock
    # The dot keeps the variables in one scope. 'exit' ends the script without an error, so it skips the last line.
    if (!$Task.Condition) { return ". $body`n`$global:BobCompleted = `$true" }

    $condition = ConvertTo-TaskBlock -ScriptBlock $Task.Condition
    "`$global:BobCondition = [bool]`$(& $condition)`nif (`$global:BobCondition) { . $body`n}`n`$global:BobCompleted = `$true"
}

# Returns the text of a script block, with braces. $using:Name becomes $Name, except in isolated blocks.
function ConvertTo-TaskBlock {
    param ([scriptblock]$ScriptBlock)

    $ast = $ScriptBlock.Ast
    $text = $ast.Extent.Text
    $references = Get-UsingReference -ScriptBlock $ScriptBlock | Where-Object { !$_.Isolated }
    foreach ($reference in $references | Sort-Object Offset -Descending) {
        $start = $text.IndexOf('using:', $reference.Offset - $ast.Extent.StartOffset, [StringComparison]::OrdinalIgnoreCase)
        $text = $text.Remove($start, 'using:'.Length)
    }

    # A block from [scriptblock]::Create() has no braces
    $null -eq $ast.Parent ? "{$text`n}" : $text
}
