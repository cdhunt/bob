---
name: taskgraph
description: Runs several shell or PowerShell steps as a dependency graph, in parallel where possible, with one short report and an exit code. Use it for a build, lint, test and package run, for the same check on several projects or versions, or when the user mentions bob, TaskGraph or a .graph.ps1 file. Not for one command, or for steps where you must read a result before you can decide the next step.
---

# TaskGraph

Write the steps as tasks. A task that uses `$using:Other` waits for the task `Other`. All other tasks run in parallel.

It needs PowerShell 7.6 or later (`pwsh`) and the module [bob](https://github.com/cdhunt/bob) 1.2 or later. If the runner says that bob is not installed, ask the user before you install it.

## Run a graph

`scripts/Invoke-Graph.ps1` is in the directory of this skill. Call it by its full path, from the root of the project.

For a one-time graph, send it to standard input. Quote `'EOF'`, or the shell changes `$using:`.

```bash
pwsh -NoProfile -File <skill>/scripts/Invoke-Graph.ps1 - <<'EOF'
Run Lint { npm run lint }
Run Test { npm test }
Run Build -DependsOn Lint, Test { npm run build }
EOF
```

In PowerShell, pipe a single-quoted here-string to the same command.

Save a graph that will be used again as `<name>.graph.ps1`:

```bash
pwsh -NoProfile -File <skill>/scripts/Invoke-Graph.ps1 ci.graph.ps1 -Plan                       # check it, run no task
pwsh -NoProfile -File <skill>/scripts/Invoke-Graph.ps1 ci.graph.ps1                             # all tasks
pwsh -NoProfile -File <skill>/scripts/Invoke-Graph.ps1 ci.graph.ps1 Pack Configuration=Release  # Pack and what it needs
```

Use `-Plan` first if the graph changes the project or anything outside it, and check that the arrows are what you want. If a run may take longer than your command timeout, add `-Live` and run it in the background.

## Read the report

```text
FAILED 1 succeeded, 1 failed, 1 skipped in 4.2s
OK   Lint 2.1s
    No problems found
FAIL Test 4.0s: Task 'Test' failed (graph.ps1:2): Program "node" ended with non-zero exit code: 1 (0x00000001).
    ... the log of the task ...
SKIP Build: a task failed
Complete logs (.log) and outputs (.out): /tmp/bob-runs/20260101-120000-a1b2c3
```

| Exit code | Meaning |
|---|---|
| 0 | Every task succeeded, or was skipped by a condition |
| 1 | A task failed. Tasks that were already running have finished, and the others did not start. |
| 2 | The graph is not valid. No task ran. |

The report shortens long text. To see more, read `<Task>.log` in the directory on the last line instead of running the task again. After a fix, you can run only the failed task by its name.

## Write tasks

There are two keywords. Both take `-DependsOn A, B` and `-If { condition }`.

| | `Run Name { }` | `Task Name { }` |
|---|---|---|
| Use it for | Commands that work on the project, such as tests | Steps that make files or data for other tasks |
| Starts in | The project directory | An empty temporary directory of its own, deleted at the end |
| `$using:Name` gives | What it printed, as text | The objects it returned |

```powershell
param ([string] $Configuration = 'Debug')

Task Version { (Get-Content $ProjectRoot/package.json | ConvertFrom-Json).version }

Run Test { dotnet test -c $using:Configuration }

Task Compile {
    Import-TaskItem ./src                                        # project -> task directory
    dotnet build ./src -c $using:Configuration -o ./bin | Write-Host
    Get-Item ./bin                                               # the output of this task
}

Task Pack -DependsOn Test {
    Compress-Archive "$using:Compile/*" "app-$using:Version.zip"
    Export-TaskItem "app-$using:Version.zip" ./output            # task directory -> project
}
```

Rules:

- A task sees no variables or functions from outside its block. Use `$using:Name` for the output of a task or for a parameter. `$ProjectRoot` is always there.
- To call a method, use parentheses: `($using:Name).Trim()`.
- Any error makes the task fail, including a native command with a nonzero exit code. If that code is a normal result, such as from `grep` without a match, set `$PSNativeCommandUseErrorActionPreference = $false` in the task and check `$LASTEXITCODE`.
- In `Task`, add `| Write-Host` to native commands. Otherwise their text becomes the output of the task, and is lost if the command fails. `Run` keeps it.
- In `Task`, return files with `Get-Item`, and copy what must remain with `Export-TaskItem`.
- Names of tasks and parameters have letters, digits and underscores. Some are reserved, such as `Host`, `Error`, `Input` and `Count`.
- End a task early with `return`, or make it fail with `throw`. Do not use `exit`.
- A loop can create tasks. The block does not see the loop variable, so make the block from text:

```powershell
foreach ($project in 'api', 'web') {
    Run "Test_$project" ([scriptblock]::Create("npm test --prefix $project"))
}
```

## Use secrets

Never write a secret in a graph or on the command line. Declare a parameter that reads it from where the user keeps it, as a `SecureString` or `PSCredential`:

```powershell
param ([securestring] $ApiKey = (ConvertTo-SecureString $env:API_KEY -AsPlainText))

Run Upload { Invoke-RestMethod https://example.com/upload -Method Post -Authentication Bearer -Token $using:ApiKey }
```

Use `ConvertFrom-SecureString $using:ApiKey -AsPlainText` only in the command that needs plain text. The report, the logs and the saved outputs show `***` instead of the secret, but a changed or shortened secret is not recognized, so do not print it.

## Work safely

- Tasks are not a sandbox. Your rules for commands, such as asking the user before you delete, push or publish something, also hold for commands in a task.
- Tasks that write to the same place must not run in parallel. Common conflicts are two git commands that change the repository, two package installs in one directory, two builds with the same output directory, and two servers on one port. Connect such tasks with `-DependsOn`.
- All tasks share the environment variables of one process.
- Read a graph file that you did not write before you use it. Even `-Plan` runs the code outside the tasks.
