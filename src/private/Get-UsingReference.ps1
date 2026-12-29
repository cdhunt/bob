# Finds each $using: variable of a script block.
#
# Isolated is true for a block that may run in another scope, where PowerShell itself resolves $using: from the
# variables of the task: the argument of ForEach-Object -Parallel, Start-Job and similar commands, or a block that
# is stored in a variable. Its $using: must stay, and may refer to a local variable of the task.
function Get-UsingReference {
    param ([scriptblock]$ScriptBlock)

    $uses = $ScriptBlock.Ast.FindAll({
            $args[0] -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $args[0].Extent.Text -match '^[$@]\{?using:'
        }, $true)

    foreach ($use in $uses) {
        $isolated = $false
        $node = $use
        while ($node -ne $ScriptBlock.Ast -and !$isolated) {
            if ($node -is [System.Management.Automation.Language.ScriptBlockExpressionAst]) {
                $isolated = Test-IsolatedScriptBlock -Ast $node
            }
            $node = $node.Parent
        }

        [pscustomobject]@{
            Name     = $use.VariablePath.UserPath
            Isolated = $isolated
            Offset   = $use.Extent.StartOffset
            Line     = $use.Extent.StartLineNumber
        }
    }
}

function Test-IsolatedScriptBlock {
    param ([System.Management.Automation.Language.ScriptBlockExpressionAst]$Ast)

    $parent = $Ast.Parent
    if ($parent -is [System.Management.Automation.Language.CommandParameterAst]) { $parent = $parent.Parent }

    if ($parent -is [System.Management.Automation.Language.CommandAst]) {
        switch ($parent.GetCommandName()) {
            { $_ -in 'Start-Job', 'sajb', 'Start-ThreadJob', 'Invoke-Command', 'icm' } { return $true }
            { $_ -in 'ForEach-Object', 'foreach', '%' } {
                $parameters = $parent.CommandElements.Where{ $_ -is [System.Management.Automation.Language.CommandParameterAst] }
                # -Pa is the shortest form of -Parallel that parameter binding could accept
                return [bool]$parameters.Where{ $_.ParameterName -match '^pa' -and 'Parallel' -like "$($_.ParameterName)*" }
            }
        }
        return $false
    }

    # $block = { ... }
    if ($parent -is [System.Management.Automation.Language.CommandExpressionAst]) { $parent = $parent.Parent }
    if ($parent -is [System.Management.Automation.Language.PipelineAst]) { $parent = $parent.Parent }
    $parent -is [System.Management.Automation.Language.AssignmentStatementAst]
}
