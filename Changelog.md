# Changelog

<!-- The section for the current major.minor version becomes the release notes on the PowerShell Gallery. -->

## 1.2

bob supports secrets. Pass them to tasks as `SecureString` or `PSCredential` objects, or return them from a task. If their text appears in a log, in the progress display or in an error, bob replaces it with `***`. The new command `Hide-TaskSecret` does the same for other text, such as the output of a task.

bob.builder hides the API key from `PSPublishApiKey` in the logs and errors of all tasks, and now needs bob 1.2.

The runner of the taskgraph skill also hides secrets in its report, and now needs bob 1.2.

## 1.1

The new module bob.builder builds, tests and publishes PowerShell modules with a task graph. bob itself has no changes.

The task `Docs` of bob.builder needs Build-Docs 0.2.1 or later, which also documents compiled modules.

## 1.0

bob is now a task graph. Tasks that use the output of another task, or name it with `-DependsOn`, wait for it. All other tasks run in parallel. `Task -If` decides at run time whether a task runs.

### Breaking changes

- The `Job` and `Stage` classes, `New-BuildJob`, `Invoke-Builder`, the stage commands and YAML build files are gone. Define tasks with `TaskGraph` and `Task`, and run them with `Invoke-TaskGraph`.
- PowerShell 7.6 is the minimum version.
