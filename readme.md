# Bob

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/mark-dark.svg">
  <img src="assets/mark.svg" alt="bob logo" align="right" width="90" height="90">
</picture>

Bob runs a graph of PowerShell tasks. When a task uses the output of another task, it waits for that task. Everything else runs in parallel, similar to `docker buildx`.

[![Build](https://github.com/cdhunt/bob/actions/workflows/powershell.yml/badge.svg?branch=main)](https://github.com/cdhunt/bob/actions/workflows/powershell.yml)
[![PowerShell Gallery](https://img.shields.io/powershellgallery/v/bob)](https://www.powershellgallery.com/packages/bob)
[![Downloads](https://img.shields.io/powershellgallery/dt/bob)](https://www.powershellgallery.com/packages/bob)

```powershell
$graph = TaskGraph {
    Task Version { '1.2.3' }

    Task Compile {
        Import-TaskItem ./src
        dotnet build ./src -o ./bin -p:Version=$using:Version | Write-Host
        Get-Item ./bin
    }

    Task Test {
        dotnet vstest "$using:Compile/App.Tests.dll" | Write-Host
    }

    Task Pack {
        Compress-Archive "$using:Compile/*" "app.$using:Version.zip"
        Export-TaskItem "app.$using:Version.zip" ./output
    }
}
```

`Compile` waits for `Version`. `Test` and `Pack` both wait for `Compile`, then run at the same time. Show the graph to check this:

```text
PS> $graph
Version
Compile <- Version
Test    <- Compile
Pack    <- Compile, Version
```

Run everything, or only some tasks and what they need:

```powershell
$result = $graph | Invoke-TaskGraph
$result = $graph | Invoke-TaskGraph -Target Pack   # does not run Test

$result.Success
$result.Tasks.Version.Output
$result.Tasks.Values                               # status, duration and output of each task
```

[samples/build.ps1](samples/build.ps1) is a complete example.

## Install

```powershell
Install-PSResource bob
```

Needs PowerShell 7.6 or later.

## Build PowerShell modules

[bob.builder](builder/readme.md) is a second module with ready-made tasks to build, test and publish PowerShell modules.

## Use it with an AI agent

[skills/taskgraph](skills/taskgraph/SKILL.md) is a skill that teaches coding agents to write and run task graphs. Copy the directory to where your agent looks for skills, such as `~/.claude/skills` for Claude Code.

It includes a [runner](skills/taskgraph/scripts/Invoke-Graph.ps1) for graph files, which writes a short report and sets the exit code. The runner adds the keyword `Run`, for commands that work in the project directory.

## Use the output of a task

- Everything a task writes to the output stream is its output: `$null` for no items, the item itself for one, and an array for more.
- Commands such as `dotnet` and `git` write to the output stream too. Add `| Write-Host` to send their text to the log instead.
- Return files with `Get-Item`, not as relative paths. The next task has a different current directory.
- Tasks share the same objects, not copies. Do not change the output of another task.

## Wait for a task without using its output

Name the tasks with `-DependsOn`:

```powershell
$graph = TaskGraph {
    Task Lint { Write-Host "linting" }
    Task Test { Write-Host "testing" }
    Task Publish -DependsOn Lint, Test { "published" }
}
```

You can combine it with `$using:` and `-If`. If a task in `-DependsOn` is skipped, this task is skipped too.

A mistyped name, a duplicate name or a circular dependency is an error before any task runs.

## Pass in values

A task cannot see the variables and functions of your session. Pass values with `-Parameter`, and use them like the output of a task:

```powershell
$graph = TaskGraph {
    Task Greet { "Hello $using:Name1" }
}
$graph | Invoke-TaskGraph -Parameter @{ Name1 = 'Bob' }
```

## Use secrets

Pass a secret as a `SecureString` or `PSCredential` object. The task gets the same object, and converts it to plain text only where a command needs that:

```powershell
$graph = TaskGraph {
    Task Upload {
        Invoke-RestMethod https://example.com/upload -Method Post -Authentication Bearer -Token $using:ApiKey
    }
    Task Push {
        ConvertFrom-SecureString $using:ApiKey -AsPlainText | docker login -u me --password-stdin | Write-Host
    }
}
$graph | Invoke-TaskGraph -Parameter @{ ApiKey = Read-Host 'API key' -AsSecureString }
```

A task can also return a secret, for example from `Get-Secret` of the module SecretManagement. In CI, use `ConvertTo-SecureString $env:API_KEY -AsPlainText`.

If the text of a secret appears in a log, in the progress display or in the error of a task, Bob replaces it with `***`. This includes its Base64 and URL encoding, and the Base64 form of `user:password` for a credential. User names are not hidden.

This is a safety net, not a guarantee:

- Only `SecureString` and `PSCredential` objects count as secrets, also inside arrays, hashtables and custom objects. Bob does not know about a secret in a plain string.
- A secret that a task returns is known when that task ends. If the task itself prints it, the progress display may already have shown it, but the saved log hides it.
- Bob cannot find a secret that was split, shortened or encoded in another way. It also does not see text that a task writes with `[Console]::WriteLine` or to a file.
- The output of a task is data for other tasks, so it is not changed. Before you print or save it, use `$text | Hide-TaskSecret $result`.
- An error that contained a secret is replaced by a copy without the original exception.
- PowerShell encrypts a `SecureString` in memory only on Windows. To search the logs, Bob decrypts the secrets for a moment each time there is new text.

## Run a task only if a condition is true

`-If` takes a condition that is checked when the task is about to start. It can use the output of other tasks:

```powershell
$graph = TaskGraph {
    Task Branch { git branch --show-current }
    Task Pack { Get-Date }
    Task Deploy -If { $using:Branch -eq 'main' } { "Deploying $using:Pack" }
    Task Notify { "Deployed: $using:Deploy" }
}
```

On another branch, `Deploy` is skipped, and so is `Notify` because it needs the output of `Deploy`. This is not a failure: the other tasks run and `$result.Success` is true. `$result.Tasks.Deploy.SkipReason` tells why a task was skipped.

- A reference in the condition makes the task wait, like a reference in the task.
- The condition is checked after everything the task depends on has finished. In the example, `Pack` always runs.
- The result counts as true or false as in an `if` statement. The string `'false'` is true.
- An error in the condition makes the task fail.
- If later tasks should run anyway, use an `if` statement inside the task instead of `-If`. The task then succeeds without output.

## Work with files

Each task starts in its own empty temporary directory, so parallel tasks can write `./out.txt` without a conflict. Bob deletes the directories when the graph ends. `-KeepWorkspace` keeps them, and the `Workspace` property of the result has their location.

| In a task | |
|---|---|
| `Import-TaskItem ./src` | Copies from the project to the task directory. |
| `Export-TaskItem app.zip ./output` | Copies from the task directory to the project. If two tasks export the same file, the second one fails. |
| `$ProjectRoot` | The project directory, to read files in place. |

The second argument of both commands is a directory. The project is the current location when you create the graph, or the value of `-ProjectRoot`.

This is not a sandbox. Bob cannot stop these:

- Writing to an absolute path works from any task.
- .NET methods such as `[IO.File]::WriteAllText('out.txt', '')` resolve relative paths against the directory of the process, not of the task. Use `"$PWD/out.txt"`.
- All tasks share environment variables, so a change to `$env:PATH` affects the others.

## When a task fails

A task fails on any error, including a native command with a nonzero exit code. Running tasks finish, and tasks that have not started are skipped. `Invoke-TaskGraph` returns the result, then writes an error for each failed task. In a build script, use `-ErrorAction Stop`.

To end a task early, use `return`. `exit` makes the task fail.

## Progress

An interactive terminal shows a live view. When the output is redirected or the `CI` environment variable is set, each event is a line of its own:

```text
#1 [Version] START
#1 [Version] DONE 0.1s
#2 [Compile] START
```

Choose with `-Progress Tty`, `Plain` or `None`. The `Log` property of each task result has its log.

## How it works

[How Bob Works](docs/how-bob-works.md) explains how bob builds and runs a graph, for people who want to change or debug it.

## Build

```powershell
./build.ps1 Build, Test
```

The modules are in `publish/bob` and `publish/bob.builder`. The build needs PowerShell 7.6 or later. [build.ps1](build.ps1) uses bob.builder, so both modules build themselves from source.

## Changelog and license

See the [changelog](Changelog.md) for the changes in each version. Licensed under the [Apache License 2.0](LICENSE).
