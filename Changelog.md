# Changelog

<!-- The section for the current major.minor version becomes the release notes on the PowerShell Gallery. -->

## 1.1

The new module bob.builder builds, tests and publishes PowerShell modules with a task graph. bob itself has no changes.

The task `Docs` of bob.builder needs Build-Docs 0.2.1 or later, which also documents compiled modules.

## 1.0

bob is now a task graph. Tasks that use the output of another task, or name it with `-DependsOn`, wait for it. All other tasks run in parallel. `Task -If` decides at run time whether a task runs.

### Breaking changes

- The `Job` and `Stage` classes, `New-BuildJob`, `Invoke-Builder`, the stage commands and YAML build files are gone. Define tasks with `TaskGraph` and `Task`, and run them with `Invoke-TaskGraph`.
- PowerShell 7.6 is the minimum version.
