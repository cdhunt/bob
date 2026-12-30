# CLAUDE.md

This repository has two PowerShell modules and an agent skill. All need PowerShell 7.6 or later.

- **bob** (`src/`): runs a graph of tasks in parallel. `$using:Other` in a task both reads the output of `Other` and makes the task wait for it.
- **bob.builder** (`builder/`): `Invoke-ModuleBuild`, ready-made bob tasks to build, test and publish PowerShell modules.
- **taskgraph** (`skills/taskgraph/`): a skill with `Invoke-Graph.ps1`, a runner for graph files. It uses the public commands of bob and the `References` property of its tasks.

User documentation is in `readme.md` and `builder/readme.md`. Read them for behavior; this file covers what you need to change the code.

## Commands

```powershell
./build.ps1 Build                   # assembles both modules into publish/
./build.ps1 Build, Test             # what to run before you finish; takes about 4 minutes
./build.ps1 Test -Prebuilt          # tests the modules that are already in publish/, as CI does
```

`Docs` writes Markdown help into `docs/` and `builder/docs/`. `Publish` needs `PSPublishApiKey` and is normally done by CI.

For quick feedback, build, then call Pester 6 directly:

```powershell
./build.ps1 Build
Invoke-Pester ./test/bob.Tests.ps1 -FullNameFilter 'Conditions*'
```

- **The tests load `publish/`, not `src/`.** Run `Build` after each change, or a direct Pester run tests the old code. (`./build.ps1 Test` without `-Prebuilt` assembles the modules itself, but does not update `publish/`.)
- To run all tests faster, build once, then start several `pwsh` processes at the same time, each with its own part. `test/bob.Tests.ps1` and `test/skill.Tests.ps1` take about 30 seconds each. `builder/test` takes almost 3 minutes, about 2 of them in `Describe 'Testing a module'`, so give that block its own process with `-FullNameFilter 'Testing a module*'`.
- Split by file or `Describe`, not by single test: tests in a `Describe` can use files from earlier ones. Check that the numbers of passed tests add up to the total, because a filter that matches too little does not fail.
- `Test` installs Pester and other missing modules for the current user.

## How a build works

`build.ps1` runs `bootstrap.ps1`, which copies both modules to `.bootstrap/` and imports them from there. The repository then builds itself with its own source, so a bug in `src/` or `builder/src/` can break the build itself.

The `.psm1` files in the source do not load any functions. The build (and `bootstrap.ps1`, separately) appends a dot-source line for each file in `public/` and `private/`, and generates the manifest. Therefore:

- Do not import `src/bob.psm1` directly.
- A new function needs only a file in `public/` (exported) or `private/`. Files in `internal/` are copied, but not loaded.
- A new alias must be added to `AliasesToExport` in `build.ps1`. The first test in `test/bob.Tests.ps1` lists all exported commands and aliases.
- Other files, such as `src/bob.format.ps1xml`, must be named in `Files` in `build.ps1`.

`publish/`, `.bootstrap/`, `output/` and `testResults.xml` are generated and ignored by git.

## How bob runs a graph

1. `New-GraphTask` finds the `$using:` references in the AST with `Get-UsingReference`. `New-TaskGraph` combines them with `-DependsOn`, and rejects duplicates, unknown names and cycles.
2. `Invoke-TaskGraph` selects the targets and checks the references. Its loop then starts each task whose dependencies have succeeded, up to `-ThrottleLimit`.
3. `Start-GraphTask` creates a runspace and a temporary directory for each task. It adds the functions of `internal/TaskCommands.ps1` and read-only variables: `$ProjectRoot`, `$BobContext` and the referenced values.
4. `ConvertTo-TaskScript` turns `$using:Name` into `$Name` in the text of the task, and adds the condition of `-If`.
5. `Receive-TaskLog` collects the log, and `Complete-GraphTask` sets the output, the error and the status.

Things that are easy to break:

- **The classes in `bob.psm1` only hold data.** Do not add methods: a call from another runspace would wait for the runspace that created the class.
- **Isolated references.** In `ForEach-Object -Parallel`, `Start-ThreadJob` and similar commands, and in blocks stored in a variable, PowerShell resolves `$using:` itself. Those references stay as they are, and are not checked, because they can refer to a local variable.
- **Line numbers.** `Get-TaskErrorLocation` depends on the exact line layout from `ConvertTo-TaskScript`: the condition starts on line 1, and the task on the line after it. The `Run` keyword of the skill keeps line numbers right in a similar way. Change them together.
- **`exit` detection.** `$BobCompleted` is set on the last line of the task script. If it is missing, the task called `exit` and fails.
- **Reserved names.** Task and parameter names become variables and dictionary keys. Add new internal variables to the list in `Assert-TaskName`.
- **Dictionaries keyed by user names.** A key can hide a property such as `Keys`. Existing code uses `get_Keys()` and `get_Values()` where names are not checked yet.
- **Failed or skipped.** After a failure, no new task starts. A false `-If` skips only the task and its dependents, and the graph can still succeed.
- **Secrets.** Text from a task must go through `Hide-SecretText` or `Hide-ErrorSecret` before it is stored or shown. Keep `SecureString` objects, and do not store the result of `Get-SecretText`.
- **Order of results.** `Invoke-TaskGraph` returns the result first, and then writes the errors.

## How bob.builder is organized

- `private/New-StandardTask.ps1` defines the graph, with other `Module` and `Publish` tasks for `-Prebuilt`. The work is in `internal/BuildTasks.psm1`, which each task imports into its own runspace with `Import-Module $using:Builder`.
- `private/Resolve-ModuleSetting.ps1` checks the settings and fills in defaults. A new setting must be added to its `-Allowed` list and to the help of `Invoke-ModuleBuild`.
- `internal/Invoke-Test.ps1` runs in a separate process and **must also work in Windows PowerShell 5.1**: no ternary, `??` or other PowerShell 7 syntax.
- `Test` copies the modules, the tests and the paths in `-Test @{ Include = ... }` to a temporary directory. If a test needs another file of the project, add it to `Include` in `build.ps1`.

## Conventions

- Public functions have comment-based help, which `Docs` turns into Markdown. Private functions have a short comment that explains the purpose or a non-obvious reason.
- Write comments, help, errors and documentation in short, plain sentences.
- Tests are named for the behavior, such as `It 'skips the task and its dependents if the condition is false'`, and use `-ForEach` with a `Label` for variants. Use `InModuleScope bob` to test private functions.
- The code runs on Windows and Linux. Use `[System.IO.Path]` or `Join-Path`, and `-LiteralPath` for paths from users.
- When behavior changes, update the readme of the module and, if it affects graph files, `skills/taskgraph/SKILL.md`. Tests check the frontmatter of `SKILL.md` and the syntax of its PowerShell examples.

## Versions and releases

- `version.json` has the major and minor version. [nbgv](https://github.com/dotnet/Nerdbank.GitVersioning) adds the rest from the git history.
- `Changelog.md` needs a section `## <major>.<minor>` for the current version, or the build fails. It becomes the release notes on the PowerShell Gallery.
- `RequiredModules` in `build.ps1` has the lowest version of bob that bob.builder works with. Raise it if bob.builder uses something new in bob.
- `.github/workflows/powershell.yml` builds once, and tests that build on Linux (PowerShell 7.6 and 7.7) and Windows. Starting the workflow by hand from `main` publishes both modules.
