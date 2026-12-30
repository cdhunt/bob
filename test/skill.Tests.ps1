BeforeAll {
    $script:runner = "$PSScriptRoot/../skills/taskgraph/scripts/Invoke-Graph.ps1"
    # The runner must find the built module, not an installed one
    $script:modulePath = $env:PSModulePath
    $env:PSModulePath = (Resolve-Path "$PSScriptRoot/../publish").Path + [IO.Path]::PathSeparator + $env:PSModulePath

    # Runs the runner as an agent does: in a new process, with the graph in standard input or in a file
    function Invoke-Runner([string]$Text, [string[]]$Argument) {
        Push-Location $TestDrive
        try {
            $output = if ($Text) { $Text | pwsh -NoProfile -File $runner - @Argument } else { pwsh -NoProfile -File $runner @Argument }
            [pscustomobject]@{ ExitCode = $LASTEXITCODE; Text = $output -join "`n"; Report = "$($output[-1])" -replace '^Complete.*?\): ' }
        }
        finally { Pop-Location }
    }
}

AfterAll { $env:PSModulePath = $script:modulePath }

Describe 'Graph runner' {
    Context 'when a task fails' {
        BeforeAll {
            $script:result = Invoke-Runner @'
Task Items { 1..100 }
Run Bad -DependsOn Items {
    'before'
    pwsh -NoProfile -Command "'a detail'; exit 3"
}
Task After { $using:Bad }
'@
        }
        It 'has exit code 1' { $result.ExitCode | Should -Be 1 }
        It 'starts with the summary' { $result.Text | Should -Match '^FAILED 1 succeeded, 1 failed, 1 skipped in ' }
        It 'shows the line and what the command printed' {
            $result.Text | Should -Match "FAIL Bad .*\(graph\.ps1:4\).*exit code: 3"
            $result.Text | Should -Match "    before\n    a detail"
        }
        It 'shows skipped tasks' { $result.Text | Should -Match 'SKIP After: a task failed' }
        It 'shortens long output, and saves all of it' {
            $result.Text | Should -Match '\.\.\. 85 more lines \.\.\.'
            Get-Content (Join-Path $result.Report 'Items.out') | Should -HaveCount 100
        }
    }

    Context 'with a graph file' {
        BeforeAll {
            Set-Content $TestDrive/a.graph.ps1 @'
param ([int] $Size = 2, [bool] $Fast = $false, [string] $Mode = 'x')
Task Show { "$using:Size $using:Fast $using:Mode" }
Run Where { "in $((Get-Location).Path)" }
Run Next { "got $using:Where" }
Task Maybe -If { $using:Fast } { 'never' }
foreach ($name in 'api', 'web') { Run "Test_$name" ([scriptblock]::Create("'hi $name'")) }
'@
        }
        It 'runs all tasks with the defaults' {
            $result = Invoke-Runner -Argument a.graph.ps1
            $result.ExitCode | Should -Be 0
            $result.Text | Should -Match '^SUCCEEDED 5 succeeded, 0 failed, 1 skipped'
            $result.Text | Should -Match '    2 False x'
            $result.Text | Should -Match ([regex]::Escape("got in $((Get-Item $TestDrive).FullName)"))
            $result.Text | Should -Match '    hi web'
        }
        It 'takes tasks and parameters' {
            $result = Invoke-Runner -Argument a.graph.ps1, Show, 'Size=5', 'Fast=true', 'Mode=a=b,c'
            $result.Text | Should -Match '^SUCCEEDED 1 succeeded, 0 failed, 0 skipped'
            $result.Text | Should -Match '    5 True a=b,c'
        }
        It 'shows the plan without running a task' {
            $result = Invoke-Runner -Argument a.graph.ps1, -Plan
            $result.ExitCode | Should -Be 0
            $result.Text | Should -Match '^VALID 6 tasks'
            $result.Text | Should -Match '  Next <- Where'
            $result.Text | Should -Match '  Maybe \[conditional\]'
            $result.Text | Should -Not -Match 'hi web'
        }
    }

    It 'hides secrets in the report and the saved files' {
        $result = Invoke-Runner @'
param ([securestring] $Key = (ConvertTo-SecureString 'token-123' -AsPlainText))
Run Show { "run $(ConvertFrom-SecureString $using:Key -AsPlainText)" }
Task Data { [pscustomobject]@{ Value = ConvertFrom-SecureString $using:Key -AsPlainText } }
'@
        $result.ExitCode | Should -Be 0
        $result.Text | Should -Match '    run \*\*\*'
        $result.Text | Should -Not -Match 'token-123'
        $files = Get-ChildItem $result.Report -Include *.log, *.out -Recurse
        $files | Should -HaveCount 3
        $files | Get-Content -Raw | Should -Not -Match 'token-123'
    }

    It 'rejects <Label> with exit code 2' -ForEach @(
        @{ Label = 'an unknown reference'; Graph = 'Task A { $using:Bb }'; Argument = @(); Message = '*uses $using:Bb on line 1*' }
        @{ Label = 'an unknown task'; Graph = 'Task A { 1 }'; Argument = 'B'; Message = "*no task 'B'. The tasks are: A*" }
        @{ Label = 'an unknown parameter'; Graph = 'Task A { 1 }'; Argument = 'B=1'; Message = "*no parameter 'B'*" }
        @{ Label = 'a value of the wrong type'; Graph = 'param ([int] $N) Task A { $using:N }'; Argument = 'N=x'; Message = '*N*' }
        @{ Label = 'a secret on the command line'; Graph = 'param ([securestring] $Key) Task A { $using:Key }'; Argument = 'Key=x'; Message = "*'Key' is a secret*" }
        @{ Label = 'a reserved parameter name, also with -Plan'; Graph = 'param ($Count) Task A { $using:Count }'; Argument = '-Plan'; Message = "*'Count' cannot be a parameter name*" }
        @{ Label = 'a syntax error'; Graph = 'Run A { if ( }'; Argument = @(); Message = '*Line 1: Missing condition*' }
    ) {
        $result = Invoke-Runner $Graph $Argument
        $result.ExitCode | Should -Be 2
        $result.Text | Should -BeLike "INVALID $Message"
    }
}

Describe 'SKILL.md' {
    BeforeAll { $script:skill = (Get-Content "$PSScriptRoot/../skills/taskgraph/SKILL.md" -Raw).Replace("`r", '') }

    It 'has the name of its directory, and a description that is not too long' {
        $skill | Should -Match '\A---\nname: taskgraph\ndescription: .{1,1024}\n---\n'
    }

    It 'has examples without syntax errors' {
        $examples = [regex]::Matches($skill, '(?ms)^```powershell\n(.*?)^```')
        $examples.Count | Should -BeGreaterThan 0
        foreach ($example in $examples) {
            $errors = $null
            $null = [System.Management.Automation.Language.Parser]::ParseInput($example.Groups[1].Value, [ref]$null, [ref]$errors)
            $errors | Should -BeNullOrEmpty
        }
    }
}
