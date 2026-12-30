# How Bob Works

This page explains how bob builds and runs a task graph, for people who want to change or debug it. To learn how to write tasks, see the [readme](../readme.md).

There are two phases. `TaskGraph { }` builds and checks the graph without running any task. `Invoke-TaskGraph` then runs it. This page uses one example:

```powershell
$graph = TaskGraph {
    Task Version { '1.2.3' }
    Task Pack -If { $using:Version -ne '0.0.0' } { "app.$using:Version.zip" }
}
$graph | Invoke-TaskGraph
```

`TaskGraph` and `Task` are aliases of `New-TaskGraph` and `New-GraphTask`.

## Phase 1: Build the graph

1. **Run the definition block.** [New-TaskGraph](../src/public/New-TaskGraph.ps1) runs the outer block as ordinary PowerShell, so loops and `if` work there. Each `Task` call returns a `GraphTask` object. Anything else in the output is an error, and so is a duplicate name.

2. **Define each task.** [New-GraphTask](../src/public/New-GraphTask.ps1) checks the name, because it later becomes a variable. It stores the script block without running it, and collects the `$using:` references from the condition and the body.

3. **Find the references.** [Get-UsingReference](../src/private/Get-UsingReference.ps1) searches the syntax tree, not the text. It marks a reference as `Isolated` if it is in a block that may run in another scope, such as the block of `ForEach-Object -Parallel`. PowerShell resolves `$using:` itself there.

4. **Connect the tasks.** When all tasks are known, `New-TaskGraph` sets the `DependsOn` property of each task: the references that match a task, and the names from `-DependsOn`. This is why the order of the definitions does not matter. An unknown name in `-DependsOn` is an error here. An unknown `$using:` name is checked in phase 2, because it could be a parameter.

5. **Reject cycles.** [Find-TaskCycle](../src/private/Find-TaskCycle.ps1) does a depth-first search and reports the path, such as `A -> B -> A`.

## Phase 2: Run the graph

### Set up

1. **Select and check.** [Invoke-TaskGraph](../src/public/Invoke-TaskGraph.ps1) keeps the tasks in `-Target` and everything they need. The default is all tasks. It then checks that every reference that is not isolated is a task or a parameter.

2. **Prepare the state.** It creates a run record for each task, with the status `Pending`, and a temporary workspace.

### Loop until nothing runs

There is no order computed in advance. Each pass of the loop does these steps:

1. **Start what is ready.** A `Pending` task starts when all its dependencies have the status `Succeeded`, up to `-ThrottleLimit` tasks at a time. After a failure, no more tasks start.

   [Start-GraphTask](../src/private/Start-GraphTask.ps1) creates a directory and a new runspace for the task. It adds the commands `Import-TaskItem` and `Export-TaskItem`, and the referenced values as read-only variables. It then starts the task without waiting for it.

2. **Wait.** If no task is running, the loop ends. Otherwise it waits until a task ends or 100 ms pass, which also keeps the logs and the live view current.

3. **Collect results.** It reads the new log lines of each running task. When a task has ended, [Complete-GraphTask](../src/private/Complete-GraphTask.ps1) sets its status. The first match in this table counts:

   | Check | Status |
   |---|---|
   | The task ended with an error | `Failed` |
   | `$BobCompleted` is not set, so the task called `exit` | `Failed` |
   | `$BobCondition` is false | `Skipped` |
   | None of these | `Succeeded`, and the output is stored |

   If the condition was false, [Skip-DependentTask](../src/private/Skip-DependentTask.ps1) also skips every task that depends on this one, directly or through other tasks.

### Finish

1. **Skip the rest.** Tasks that are still `Pending` become `Skipped`, with the reason "a task failed".
2. **Clean up.** Tasks that are still running, for example after Ctrl+C, are stopped. The workspace is deleted, unless you use `-KeepWorkspace`.
3. **Return the result, then the errors.** The result comes first, and then one error for each failed task, with its file and line where possible.

## Secrets

[Find-Secret](../src/private/Find-Secret.ps1) collects the `SecureString` and `PSCredential` objects in the parameters before the first task starts, and in the output of each task when it ends. The list has secure copies, never plain text.

[Get-SecretText](../src/private/Get-SecretText.ps1) decrypts them, only when there is new text to check, and the result is not stored. There are two places where text leaves a task, and both replace secrets before they store or show it:

- `Receive-TaskLog`, for the log and the progress display.
- `Complete-GraphTask`, for the error. If it contains a secret, [Hide-ErrorSecret](../src/private/Hide-ErrorSecret.ps1) makes a new error record, because the original exception and target object could contain it too.

When a task returns a new secret, the logs so far are checked again. The output of tasks is never changed. The result keeps the list, so that `Hide-TaskSecret` can remove the secrets from other text.

## The script of a task

A task does not run its script block directly. [ConvertTo-TaskScript](../src/private/ConvertTo-TaskScript.ps1) creates a new script from its text, in which `$using:Version` becomes `$Version`. Isolated references do not change. For `Pack`, the script is:

```powershell
$global:BobCondition = [bool]$(& { $Version -ne '0.0.0' })
if ($global:BobCondition) { . { "app.$Version.zip" }
}
$global:BobCompleted = $true
```

The last line does not run if the task calls `exit`, which is how bob detects it. The position of the lines also matters: [Get-TaskErrorLocation](../src/private/Get-TaskErrorLocation.ps1) uses it to find the line of an error in the original file.

## The example, step by step

1. The first pass starts only `Version`, because `Pack` depends on it.
2. `Version` succeeds with the output `1.2.3`.
3. The next pass starts `Pack`, with `$Version` set to `1.2.3`.
4. The condition is true, so the output of `Pack` is `app.1.2.3.zip`.
5. Nothing is running or waiting, so the loop ends and `Invoke-TaskGraph` returns the result.

## Good to know

- **A failure and a false condition have different effects.** A failure stops all new tasks, even unrelated ones. A false `-If` skips only that task and the tasks that depend on it, and the graph can still succeed.
- **Tasks share output objects.** They get the same live objects, not copies, so a task that changes the output of another task can affect other tasks.
