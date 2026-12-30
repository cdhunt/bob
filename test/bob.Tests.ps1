BeforeAll {
    Import-Module "$PSScriptRoot/../publish/bob" -Force

    $script:quiet = @{ Progress = 'None' }

    function Get-Reference([scriptblock]$Block) {
        InModuleScope bob -Parameters @{ Block = $Block } { Get-UsingReference -ScriptBlock $Block }
    }
}

Describe 'Module' {
    It 'exports only the public commands' {
        $module = Get-Module bob
        $module.ExportedFunctions.Keys | Sort-Object | Should -Be 'Hide-TaskSecret', 'Invoke-TaskGraph', 'New-GraphTask', 'New-TaskGraph'
        $module.ExportedAliases.Keys | Sort-Object | Should -Be 'Task', 'TaskGraph'
    }
}

Describe 'References' {
    It 'finds <Label>' -ForEach @(
        @{ Label = 'a variable'; Block = { $using:A } }
        @{ Label = 'member access'; Block = { $using:A.Path.Length } }
        @{ Label = 'a string'; Block = { "x.$using:A.zip" } }
        @{ Label = 'a subexpression in a string'; Block = { "x $($using:A.Path)" } }
        @{ Label = 'braces'; Block = { "${using:A}x" } }
        @{ Label = 'splatting'; Block = { Get-Item @using:A } }
        @{ Label = 'a nested block'; Block = { 1 | ForEach-Object { $using:A } } }
    ) {
        $reference = Get-Reference $Block
        $reference.Name | Should -Be 'A'
        $reference.Isolated | Should -BeFalse
    }

    It 'leaves <Label> to PowerShell' -ForEach @(
        @{ Label = 'ForEach-Object -Parallel'; Block = { 1 | ForEach-Object -Parallel { $using:A } } }
        @{ Label = 'a short -Parallel'; Block = { 1 | % -Para { $using:A } -ThrottleLimit 2 } }
        @{ Label = 'Start-ThreadJob'; Block = { Start-ThreadJob { $using:A } } }
        @{ Label = 'a stored block'; Block = { $b = { $using:A } } }
    ) {
        (Get-Reference $Block).Isolated | Should -BeTrue
    }

    It 'ignores the case, and uses the name of the definition' {
        $graph = TaskGraph { Task Compile { 1 }; Task Pack { $using:compile + $using:COMPILE } }
        $graph.Tasks.Pack.DependsOn | Should -BeExactly 'Compile'
        ($graph | Invoke-TaskGraph @quiet).Tasks.Pack.Output | Should -Be 2
    }

    It 'resolves every form when the task runs' {
        $graph = TaskGraph {
            Task A { [pscustomobject]@{ Path = 'p' } }
            Task V { '1.2' }
            Task Splat { @{ InputObject = 'splatted' } }
            Task B {
                "$($using:A.Path).$using:V.zip"
                "${using:V}x"
                1 | ForEach-Object { "nested $using:V" }
                1 | ForEach-Object -Parallel { "parallel $($using:A.Path) $using:V" }
                $local = 'l'
                1 | ForEach-Object -Parallel { "local $using:local" }
                (1 | Select-Object @{ n = 'x'; e = { $using:V } }).x
                Write-Output @using:Splat
            }
        }
        $output = ($graph | Invoke-TaskGraph @quiet -ErrorAction Stop).Tasks.B.Output
        $output | Should -Be 'p.1.2.zip', '1.2x', 'nested 1.2', 'parallel p 1.2', 'local l', '1.2', 'splatted'
    }

    It 'accepts a script block from a string' {
        $graph = TaskGraph { Task A { 1 }; Task B ([scriptblock]::Create('$using:A + 1 # comment')) }
        ($graph | Invoke-TaskGraph @quiet).Tasks.B.Output | Should -Be 2
    }
}

Describe 'Validation' {
    It 'rejects <Label>' -ForEach @(
        @{ Label = 'a duplicate name'; Message = "*more than one task named 'a'*"; Block = { Task A { }; Task a { } } }
        @{ Label = 'a name with a dash'; Message = "*'a-b' is not a valid task name*"; Block = { Task a-b { } } }
        @{ Label = 'a built-in variable'; Message = "*'Host' cannot be a task name*"; Block = { Task Host { } } }
        @{ Label = 'a preference variable'; Message = '*cannot be a task name*'; Block = { Task ErrorActionPreference { } } }
        @{ Label = 'a name that hides a dictionary property'; Message = "*'Count' cannot be a task name*"; Block = { Task Count { } } }
        @{ Label = 'other output'; Message = "*also returned 'text'*"; Block = { Task A { }; 'text' } }
        @{ Label = 'an empty graph'; Message = '*has no tasks*'; Block = { } }
        @{ Label = 'a reference to itself'; Message = '*: A -> A'; Block = { Task A { $using:A } } }
        @{ Label = 'a cycle'; Message = '*: A -> B -> C -> A'; Block = { Task Start { $using:A }; Task A { $using:B }; Task B { $using:C }; Task C { $using:A } } }
        @{ Label = 'a cycle in a parallel block'; Message = '*: A -> B -> A'; Block = { Task A { 1 | ForEach-Object -Parallel { $using:B } }; Task B { $using:A } } }
    ) {
        { TaskGraph $Block } | Should -Throw $Message
    }

    It 'accepts tasks that share a dependency' {
        $graph = TaskGraph { Task D { $using:B; $using:C }; Task B { $using:A }; Task C { $using:A }; Task A { 1 } }
        ($graph | Invoke-TaskGraph @quiet).Tasks.D.Output | Should -Be 1, 1
    }

    It 'rejects an unknown reference before anything runs' {
        $graph = TaskGraph -ProjectRoot $TestDrive { Task A { 'x' > a.txt; Export-TaskItem a.txt }; Task B { $using:Typo } }
        { $graph | Invoke-TaskGraph @quiet } | Should -Throw "*Task 'B' uses `$using:Typo*"
        "$TestDrive/a.txt" | Should -Not -Exist
    }

    It 'rejects an unknown target' {
        { TaskGraph { Task A { } } | Invoke-TaskGraph @quiet -Target X } | Should -Throw "*no task named 'X'*"
    }

    It 'rejects a parameter that hides a dictionary property' {
        { TaskGraph { Task A { } } | Invoke-TaskGraph @quiet -Parameter @{ Keys = 'A' } } | Should -Throw "*'Keys' cannot be a parameter name*"
    }

    It 'rejects a parameter with the name of a task' {
        { TaskGraph { Task A { } } | Invoke-TaskGraph @quiet -Parameter @{ A = 1 } } | Should -Throw '*both a task and a parameter*'
    }
}

Describe 'Output' {
    BeforeAll {
        $graph = TaskGraph {
            Task None { }
            Task One { 'x' }
            Task Many { 1; 2; 3 }
            Task Array { , @(1, 2) }
            Task Early { 'x'; return; 'y' }
            Task Live { [System.Text.StringBuilder]::new('a') }
            Task Types { $null -eq $using:None; $using:One -is [string]; $using:Many.Count; ($using:Array).Count; ($using:Live).Append('b').ToString() }
        }
        $script:result = $graph | Invoke-TaskGraph @quiet -ErrorAction Stop
    }

    It 'has one item, several or none' {
        $result.Tasks.None.Output | Should -BeNullOrEmpty
        $result.Tasks.One.Output | Should -BeExactly 'x'
        $result.Tasks.Many.Output | Should -Be 1, 2, 3
        $result.Tasks.Array.Output.Count | Should -Be 2
        $result.Tasks.Early.Output | Should -BeExactly 'x'
    }

    It 'keeps types and live objects in other tasks' {
        $result.Tasks.Types.Output | Should -Be $true, $true, 3, 2, 'ab'
    }

    It 'does not let a task replace the output of another one' {
        $graph = TaskGraph { Task A { 1 }; Task B { $null = $using:A; $A = 2 } }
        ($graph | Invoke-TaskGraph @quiet -ErrorAction SilentlyContinue).Tasks.B.ErrorRecord | Should -BeLike '*read-only*'
    }

    It 'keeps the log of each task' {
        $graph = TaskGraph { Task A { Write-Host "one`ntwo"; Write-Warning 'careful'; Write-Verbose 'hidden'; 'out' } }
        ($graph | Invoke-TaskGraph @quiet).Tasks.A.Log | Should -Be 'one', 'two', 'WARNING: careful'
        ($graph | Invoke-TaskGraph @quiet -Verbose).Tasks.A.Log | Should -Contain 'VERBOSE: hidden'
    }
}

Describe 'Scheduling' {
    BeforeAll {
        # Each task signals the other one and waits for its signal. Only parallel tasks can both succeed.
        $script:meet = {
            Task A { ($using:Gate).A.Set(); ($using:Gate).B.Wait(20000) }
            Task B { ($using:Gate).B.Set(); ($using:Gate).A.Wait(20000) }
        }
        function New-Gate { @{ A = [System.Threading.ManualResetEventSlim]::new(); B = [System.Threading.ManualResetEventSlim]::new() } }
    }

    It 'runs independent tasks in parallel' {
        $result = TaskGraph $meet | Invoke-TaskGraph @quiet -ThrottleLimit 2 -Parameter @{ Gate = New-Gate }
        $result.Tasks.A.Output | Should -BeTrue
        $result.Tasks.B.Output | Should -BeTrue
    }

    It 'starts a task before unrelated tasks of the same depth end' {
        $graph = TaskGraph {
            Task Fast { 1 }
            Task Slow { ($using:Gate).A.Wait(20000) }
            Task Next { $null = $using:Fast; ($using:Gate).A.Set() }
        }
        ($graph | Invoke-TaskGraph @quiet -ThrottleLimit 2 -Parameter @{ Gate = New-Gate }).Tasks.Slow.Output | Should -BeTrue
    }

    It 'respects the throttle limit' {
        $graph = TaskGraph {
            foreach ($name in 'A', 'B', 'C', 'D') {
                Task $name {
                    $c = $using:Counter
                    $c.Push(1); $c.Count
                    Start-Sleep -Milliseconds 100
                    $null = $c.TryPop([ref]$null)
                }
            }
        }
        $counter = [System.Collections.Concurrent.ConcurrentStack[int]]::new()
        $result = $graph | Invoke-TaskGraph @quiet -ThrottleLimit 1 -Parameter @{ Counter = $counter } -ErrorAction Stop
        $result.Tasks.Values.Output | Should -Be 1, 1, 1, 1
    }

    It 'runs only the target and its dependencies' {
        $graph = TaskGraph { Task A { 1 }; Task B { $using:A }; Task C { $using:Missing }; Task D { $using:B } }
        $result = $graph | Invoke-TaskGraph @quiet -Target b
        $result.Tasks.Keys | Should -Be 'A', 'B'
        $result.Success | Should -BeTrue
    }

    It 'can run a graph again' {
        $graph = TaskGraph { Task A { "got $using:P" } }
        ($graph | Invoke-TaskGraph @quiet -Parameter @{ P = 1 }).Tasks.A.Output | Should -Be 'got 1'
        ($graph | Invoke-TaskGraph @quiet -Parameter @{ P = 2 }).Tasks.A.Output | Should -Be 'got 2'
    }
}

Describe 'Explicit dependencies' {
    It 'adds them to the references, once and with the defined name' {
        $graph = TaskGraph {
            Task Last -DependsOn a, B, b { $using:A; $using:C }
            Task A { 1 }; Task B { }; Task C { 3 }
        }
        $graph.Tasks.Last.DependsOn | Should -BeExactly 'A', 'C', 'B'
        ($graph | Invoke-TaskGraph @quiet -ErrorAction Stop).Tasks.Last.Output | Should -Be 1, 3
    }

    It 'waits for them, also with a condition' {
        $list = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        $graph = TaskGraph {
            Task Last -DependsOn First -If { ($using:List).Enqueue('condition'); $true } { ($using:List).Enqueue('last') }
            Task First { Start-Sleep -Milliseconds 300; ($using:List).Enqueue('first') }
        }
        $null = $graph | Invoke-TaskGraph @quiet -ThrottleLimit 2 -Parameter @{ List = $list } -ErrorAction Stop
        $list.ToArray() | Should -Be 'first', 'condition', 'last'
    }

    It 'includes them in a target' {
        $graph = TaskGraph { Task A { }; Task B { }; Task C -DependsOn A { } }
        ($graph | Invoke-TaskGraph @quiet -Target C).Tasks.Keys | Should -Be 'A', 'C'
    }

    It 'skips the task if one of them is skipped or fails' {
        $skipped = TaskGraph { Task A -If { $false } { }; Task B -DependsOn A { 1 } } | Invoke-TaskGraph @quiet
        $skipped.Tasks.B.SkipReason | Should -Be 'A was skipped'
        $failed = TaskGraph { Task A { throw 'x' }; Task B -DependsOn A { 1 } } | Invoke-TaskGraph @quiet -ErrorAction SilentlyContinue
        $failed.Tasks.B.Status | Should -Be 'Skipped'
    }

    It 'rejects unknown names and cycles' {
        { TaskGraph { Task A -DependsOn Typo { } } } | Should -Throw "Task 'A' depends on 'Typo'*"
        { TaskGraph { Task A -DependsOn A { } } } | Should -Throw '*: A -> A'
        { TaskGraph { Task A -DependsOn B { }; Task B { $using:A } } } | Should -Throw '*: A -> B -> A'
    }
}

Describe 'Conditions' {
    BeforeAll {
        $script:conditional = {
            Task Last { $using:Dependent }
            Task Branch { 'main' }
            Task Deploy -If { $using:Branch -eq $using:Expected } { "deployed $using:Branch" }
            Task Dependent { $using:Deploy }
            Task Other { $using:Branch }
        }
    }

    It 'makes the references of the condition dependencies' {
        $graph = TaskGraph { Task A { 1 }; Task C { 1 }; Task B -If { $using:a } { $using:C } }
        $graph.Tasks.B.DependsOn | Should -Be 'A', 'C'
        { TaskGraph { Task A -If { $using:B } { }; Task B { $using:A } } } | Should -Throw '*: A -> B -> A'
        { TaskGraph { Task A -If { $using:Typo } { } } | Invoke-TaskGraph @quiet } | Should -Throw '*$using:Typo*'
    }

    It 'runs the task if the condition is true' {
        $result = TaskGraph $conditional | Invoke-TaskGraph @quiet -Parameter @{ Expected = 'main' } -ErrorAction Stop
        $result.Tasks.Last.Output | Should -Be 'deployed main'
        $result.Tasks.Values.Status | Should -Not -Contain 'Skipped'
        $result.Tasks.Deploy.SkipReason | Should -BeNullOrEmpty
    }

    It 'skips the task and its dependents if the condition is false' {
        $result = TaskGraph $conditional | Invoke-TaskGraph @quiet -Parameter @{ Expected = 'dev' } -ErrorAction Stop
        $result.Success | Should -BeTrue
        $result.Tasks.Values.Status | Should -Be 'Skipped', 'Succeeded', 'Skipped', 'Skipped', 'Succeeded'
        $result.Tasks.Values.SkipReason | Should -Be 'Dependent was skipped', $null, 'condition is false', 'Deploy was skipped', $null
        $result.Tasks.Deploy.Output | Should -BeNullOrEmpty
    }

    It 'does not run the skipped task' {
        $list = [System.Collections.Concurrent.ConcurrentQueue[string]]::new()
        $null = TaskGraph { Task A -If { ($using:List).Enqueue('condition'); $false } { ($using:List).Enqueue('task') } } |
            Invoke-TaskGraph @quiet -Parameter @{ List = $list }
        $list.ToArray() | Should -Be 'condition'
    }

    It 'treats <Label> as <Expected>' -ForEach @(
        @{ Label = 'no output'; Block = { }; Expected = $false }
        @{ Label = 'zero'; Block = { 0 }; Expected = $false }
        @{ Label = 'an empty string'; Block = { '' }; Expected = $false }
        @{ Label = 'text'; Block = { 'false' }; Expected = $true }
        @{ Label = 'several items'; Block = { $false; $false }; Expected = $true }
        @{ Label = 'an early return'; Block = { return $true; $false }; Expected = $true }
        @{ Label = 'a block from a string'; Block = [scriptblock]::Create('$true # comment'); Expected = $true }
    ) {
        $result = TaskGraph { Task A -If $Block { 'ran'; return; 'never' } } | Invoke-TaskGraph @quiet -ErrorAction Stop
        $result.Tasks.A.Output | Should -Be ($Expected ? 'ran' : $null)
    }

    It 'keeps output of the condition out of the task' {
        $result = TaskGraph { Task A -If { $x = 1; $x } { $null -eq $x } } | Invoke-TaskGraph @quiet -ErrorAction Stop
        $result.Tasks.A.Output | Should -BeTrue
    }

    It 'fails when the condition calls exit' {
        $result = TaskGraph { Task A -If { exit 1 } { 1 } } | Invoke-TaskGraph @quiet -ErrorAction SilentlyContinue
        $result.Tasks.A.Status | Should -Be 'Failed'
    }

    It 'names the line of an error in the condition or the task' {
        $graph = TaskGraph {
            Task A -If {
                $null = 1
                throw 'condition error'
            } { 1 }
            Task B -If {
                $true
            } {
                $null = 1
                throw 'task error'
            }
        }
        $gate = Select-String -Path $PSCommandPath -Pattern "^ +throw '(condition|task) error'$"
        foreach ($i in 0, 1) {
            $target = ('A', 'B')[$i]
            $null = $graph | Invoke-TaskGraph @quiet -Target $target -ErrorVariable problems -ErrorAction SilentlyContinue
            $problems[0].Exception.Message | Should -BeLike "Task '$target' failed (bob.Tests.ps1:$($gate[$i].LineNumber)): * error"
        }
    }

    It 'shows conditions and skipped tasks' {
        $graph = TaskGraph { Task A -If { $false } { 1 }; Task B { $using:A } }
        ($graph | Out-String).Trim() -split '\r?\n' | Should -Be 'A [conditional]', 'B <- A'
        $lines = $graph | Invoke-TaskGraph -Progress Plain 6>&1 | ForEach-Object { "$_" }
        $lines | Should -Contain '#1 [A] SKIPPED: condition is false'
        $lines | Should -Contain '#2 [B] SKIPPED: A was skipped'
    }
}

Describe 'Failure' {
    It 'skips later tasks and lets running ones finish' {
        $gate = [System.Threading.ManualResetEventSlim]::new()
        $graph = TaskGraph {
            Task Running { ($using:Gate).Set(); Start-Sleep -Milliseconds 500; 'finished' }
            Task Bad { $null = ($using:Gate).Wait(20000); throw 'broken' }
            Task Dependent { $using:Bad }
            Task Later { $using:Running }
        }
        $result = $graph | Invoke-TaskGraph @quiet -ThrottleLimit 2 -Parameter @{ Gate = $gate } -ErrorVariable problems -ErrorAction SilentlyContinue
        $result.Success | Should -BeFalse
        $result.Tasks.Running.Output | Should -Be 'finished'
        $result.Tasks.Values.Status | Should -Be 'Succeeded', 'Failed', 'Skipped', 'Skipped'
        $problems | Should -HaveCount 1
        $problems[0].Exception.Message | Should -BeLike "Task 'Bad' failed (bob.Tests.ps1:*): broken"
    }

    It 'names the line of the error' {
        $graph = TaskGraph {
            Task A {
                $x = "a
                b"
                throw $x.Length
            }
        }
        $line = (Select-String -Path $PSCommandPath -Pattern 'throw \$x\.Length$').LineNumber
        $null = $graph | Invoke-TaskGraph @quiet -ErrorVariable problems -ErrorAction SilentlyContinue
        $problems[0].Exception.Message | Should -BeLike "*(bob.Tests.ps1:$line)*"
    }

    It 'fails on <Label>' -ForEach @(
        @{ Label = 'an exit code'; Block = { & (Get-Process -Id $PID).Path -NoProfile -Command 'exit 4' }; Message = '*exit code: 4*' }
        @{ Label = 'an exit code before Write-Host'; Block = { & (Get-Process -Id $PID).Path -NoProfile -Command 'exit 4' | Write-Host }; Message = '*exit code: 4*' }
        @{ Label = 'a cmdlet error'; Block = { Get-Item ./nope }; Message = '*nope*' }
        @{ Label = 'exit'; Block = { exit 0 }; Message = "*called 'exit'*" }
    ) {
        $result = TaskGraph { Task A $Block } | Invoke-TaskGraph @quiet -ErrorAction SilentlyContinue
        $result.Tasks.A.Status | Should -Be 'Failed'
        $result.Tasks.A.ErrorRecord.Exception.Message | Should -BeLike $Message
    }

    It 'does not fail on native error output' {
        $graph = TaskGraph { Task A { & (Get-Process -Id $PID).Path -NoProfile -Command '[Console]::Error.WriteLine("note")'; 'ok' } }
        $result = $graph | Invoke-TaskGraph @quiet -ErrorAction Stop
        $result.Tasks.A.Output | Should -Be 'ok'
        $result.Tasks.A.Log | Should -Be 'note'
    }

    It 'stops the caller with -ErrorAction Stop' {
        { TaskGraph { Task A { throw 'broken' } } | Invoke-TaskGraph @quiet -ErrorAction Stop } | Should -Throw '*broken*'
    }
}

Describe 'Secrets' {
    BeforeAll {
        # PSScriptAnalyzer does not allow ConvertTo-SecureString with plain text
        function New-TestSecret([string]$Text) { [System.Net.NetworkCredential]::new('', $Text).SecurePassword }

        $script:plain = 'p@ss w0rd/+x'
        $script:secure = New-TestSecret $plain
        $script:credential = [pscredential]::new('me', $secure)
    }

    It 'gives tasks the same type of object' {
        $graph = TaskGraph { Task A { ($using:Key).GetType().Name; ($using:Login).GetType().Name; ConvertFrom-SecureString $using:Key -AsPlainText } }
        $result = $graph | Invoke-TaskGraph @quiet -Parameter @{ Key = $secure; Login = $credential } -ErrorAction Stop
        $result.Tasks.A.Output | Should -Be 'SecureString', 'PSCredential', $plain
    }

    It 'hides <Label> in the log' -ForEach @(
        @{ Label = 'a secure string'; Block = { Write-Host "a $(ConvertFrom-SecureString $using:Key -AsPlainText) b" } }
        @{ Label = 'a password'; Block = { Write-Host "a $(($using:Login).GetNetworkCredential().Password) b" } }
        @{ Label = 'a nested secret'; Block = { Write-Host "a $(ConvertFrom-SecureString ($using:Nested).List[0].Token -AsPlainText) b" } }
        @{ Label = 'the URL encoding'; Block = { Write-Host "a $([uri]::EscapeDataString((ConvertFrom-SecureString $using:Key -AsPlainText))) b" } }
        @{ Label = 'Base64'; Block = { Write-Host "a $([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes((ConvertFrom-SecureString $using:Key -AsPlainText)))) b" } }
        @{ Label = 'basic authentication'; Block = { Write-Host "a $([Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes('me:' + ($using:Login).GetNetworkCredential().Password))) b" } }
    ) {
        $values = @{
            Key    = $secure
            Login  = $credential
            Nested = @{ List = @([pscustomobject]@{ Token = $secure }) }
        }
        # Only the parameter that the task uses, so that each kind is found by itself
        $graph = TaskGraph { Task A $Block }
        $name = $graph.Tasks.A.References[0].Name
        $result = $graph | Invoke-TaskGraph @quiet -Parameter @{ $name = $values[$name] } -ErrorAction Stop
        $result.Tasks.A.Log | Should -BeExactly 'a *** b'
    }

    It 'hides secrets in all streams, and in the plain display' {
        $graph = TaskGraph {
            Task A {
                $text = ConvertFrom-SecureString $using:Key -AsPlainText
                Write-Warning $text
                Write-Verbose $text
                Write-Error $text -ErrorAction Continue
                throw $text
            }
        }
        $all = $graph | Invoke-TaskGraph -Progress Plain -Verbose -Parameter @{ Key = $secure } -ErrorAction SilentlyContinue 6>&1
        $lines = @($all | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { "$_" })
        $lines -join "`n" | Should -Not -Match ([regex]::Escape($plain))
        $lines | Should -Contain '#1 [A] WARNING: ***'
        $lines | Should -Contain '#1 [A] VERBOSE: ***'
        $lines | Should -Contain '#1 [A] ERROR: ***'
        $lines[-1] | Should -BeLike '#1 `[A`] FAILED *: `*`*`*'
    }

    It 'hides secrets in errors, and keeps the line' {
        $graph = TaskGraph {
            Task A {
                throw [System.InvalidOperationException]::new('outer', [System.Exception]::new((ConvertFrom-SecureString $using:Key -AsPlainText)))
            }
            Task B {
                Write-Error "x $(ConvertFrom-SecureString $using:Key -AsPlainText)" -TargetObject (ConvertFrom-SecureString $using:Key -AsPlainText)
            }
        }
        foreach ($name in 'A', 'B') {
            $result = $graph | Invoke-TaskGraph @quiet -Target $name -Parameter @{ Key = $secure } -ErrorVariable problems -ErrorAction SilentlyContinue
            $problems[0].Exception.Message | Should -BeLike "Task '$name' failed (bob.Tests.ps1:*): $($name -eq 'A' ? 'outer' : 'x `*`*`*')"
            foreach ($record in $problems[0], $result.Tasks[$name].ErrorRecord) {
                "$($record.Exception) $($record.TargetObject) $($record.FullyQualifiedErrorId) $($record.CategoryInfo)" |
                    Should -Not -Match ([regex]::Escape($plain))
            }
        }
    }

    It 'does not change an error without a secret' {
        $graph = TaskGraph { Task A { throw [System.IO.IOException]::new('broken') } }
        $result = $graph | Invoke-TaskGraph @quiet -Parameter @{ Key = $secure } -ErrorAction SilentlyContinue
        $result.Tasks.A.ErrorRecord.Exception | Should -BeOfType System.IO.IOException
    }

    It 'hides a secret that a task returns, also in its own log' {
        $graph = TaskGraph {
            Task Token { Write-Host 'got token-123'; [System.Net.NetworkCredential]::new('', 'token-123').SecurePassword }
            Task Use { Write-Host "using $(ConvertFrom-SecureString $using:Token -AsPlainText)"; ($using:Token).Dispose() }
            Task Later -DependsOn Use { Write-Host 'token-123' }
        }
        $result = $graph | Invoke-TaskGraph @quiet -ErrorAction Stop
        $result.Tasks.Token.Log | Should -BeExactly 'got ***'
        $result.Tasks.Use.Log | Should -BeExactly 'using ***'
        $result.Tasks.Later.Log | Should -BeExactly '***'
    }

    It 'hides each long line of a secret with several lines' {
        $key = New-TestSecret "-----BEGIN-----`nabcdefghij`n}"
        $graph = TaskGraph { Task A { (ConvertFrom-SecureString $using:Key -AsPlainText) -split "`n" | Write-Host } }
        ($graph | Invoke-TaskGraph @quiet -Parameter @{ Key = $key }).Tasks.A.Log | Should -BeExactly '***', '***', '}'
    }

    It 'ignores empty secrets' {
        $graph = TaskGraph { Task A { Write-Host 'a b' } }
        $values = @{ Key = [securestring]::new(); Login = [pscredential]::Empty; Space = New-TestSecret ' ' }
        ($graph | Invoke-TaskGraph @quiet -Parameter $values -ErrorAction Stop).Tasks.A.Log | Should -BeExactly 'a b'
    }

    It 'does not change the output, but can hide secrets in it' {
        $graph = TaskGraph { Task A { "x $(ConvertFrom-SecureString $using:Key -AsPlainText)"; '' } }
        $result = $graph | Invoke-TaskGraph @quiet -Parameter @{ Key = $secure }
        $result.Tasks.A.Output | Should -BeExactly "x $plain", ''
        $result.Tasks.A.Output | Hide-TaskSecret $result | Should -BeExactly 'x ***', ''
    }
}

Describe 'Files' {
    BeforeEach {
        $project = (New-Item "$TestDrive/$([guid]::NewGuid())/pro[j]ect" -ItemType Directory).FullName
        $null = New-Item "$project/src/sub" -ItemType Directory
        Set-Content -LiteralPath "$project/src/a.txt" 'a'
        Set-Content -LiteralPath "$project/src/sub/b.txt" 'b'
    }

    It 'gives each task its own directory' {
        $graph = TaskGraph -ProjectRoot $project {
            Task A { 'from a' > out.txt; Get-Item out.txt }
            Task B { 'from b' > out.txt; Get-Item out.txt }
            Task Native { & (Get-Process -Id $PID).Path -NoProfile -Command '(Get-Location).Path' }
            Task Here { $PWD.ProviderPath }
            Task Read { Get-Content $using:A; Get-Content $using:B }
        }
        $result = $graph | Invoke-TaskGraph @quiet -ErrorAction Stop
        $result.Tasks.Read.Output | Should -Be 'from a', 'from b'
        Split-Path $result.Tasks.Native.Output -Leaf | Should -Be 'Native'
        Split-Path $result.Tasks.Here.Output -Leaf | Should -Be 'Here'
        Get-ChildItem -LiteralPath $project -Name | Should -Be 'src'
    }

    It 'deletes the directories, also when a task fails' {
        $graph = TaskGraph { Task A { $PWD.ProviderPath }; Task B { $null = $using:A; throw 'x' } }
        $result = $graph | Invoke-TaskGraph @quiet -ErrorAction SilentlyContinue
        $result.Tasks.A.Output | Should -Not -BeNullOrEmpty
        Split-Path $result.Tasks.A.Output | Should -Not -Exist
        $result.Workspace | Should -BeNullOrEmpty
    }

    It 'keeps the directories with -KeepWorkspace' {
        $result = TaskGraph { Task A { 'x' > kept.txt } } | Invoke-TaskGraph @quiet -KeepWorkspace
        "$($result.Workspace)/A/kept.txt" | Should -Exist
        Remove-Item -LiteralPath $result.Workspace -Recurse
    }

    It 'imports directories, files, wildcards and the whole project' {
        $graph = TaskGraph -ProjectRoot $project {
            Task Dir { Import-TaskItem ./src; Get-ChildItem -Recurse -File -Name }
            Task Into { Import-TaskItem ./src/a.txt ./x/y; Get-ChildItem -Recurse -File -Name }
            Task Wild { Import-TaskItem ./src/*.txt; Get-ChildItem -Recurse -File -Name }
            Task All { Import-TaskItem .; Get-ChildItem -Name }
            Task Root { Test-Path -LiteralPath "$ProjectRoot/src/a.txt" }
        }
        $tasks = ($graph | Invoke-TaskGraph @quiet -ErrorAction Stop).Tasks
        $tasks.Dir.Output -replace '\\', '/' | Sort-Object | Should -Be 'src/a.txt', 'src/sub/b.txt'
        $tasks.Into.Output -replace '\\', '/' | Should -Be 'x/y/a.txt'
        $tasks.Wild.Output | Should -Be 'a.txt'
        $tasks.All.Output | Should -Be 'src'
        $tasks.Root.Output | Should -BeTrue
    }

    It 'fails when there is nothing to import' {
        $result = TaskGraph -ProjectRoot $project { Task A { Import-TaskItem *.nope } } | Invoke-TaskGraph @quiet -ErrorAction SilentlyContinue
        $result.Tasks.A.ErrorRecord | Should -BeLike "*matches '``*.nope'*"
    }

    It 'exports to the project' {
        $graph = TaskGraph -ProjectRoot $project {
            Task A {
                $null = New-Item d/e -ItemType Directory
                'new' > d/e/f.txt
                Export-TaskItem d ./output
                Export-TaskItem d/e/f.txt ./output -PassThru
            }
        }
        $result = $graph | Invoke-TaskGraph @quiet -ErrorAction Stop
        Get-Content -LiteralPath "$project/output/d/e/f.txt" | Should -Be 'new'
        $result.Tasks.A.Output.FullName | Should -Be (Get-Item -LiteralPath "$project/output/f.txt").FullName
    }

    It 'does not let two tasks export the same file' {
        $graph = TaskGraph -ProjectRoot $project {
            Task A { 'a' > same.txt; Export-TaskItem same.txt out }
            Task B { $null = $using:A; 'b' > same.txt; 'b' > other.txt; Export-TaskItem other.txt, same.txt ./out/ }
        }
        $result = $graph | Invoke-TaskGraph @quiet -ErrorAction SilentlyContinue
        $result.Tasks.B.ErrorRecord | Should -BeLike "*Task 'A' already exported*"
        Get-Content -LiteralPath "$project/out/same.txt" | Should -Be 'a'
        Test-Path -LiteralPath "$project/out/other.txt" | Should -BeFalse
    }
}

Describe 'Stopping' {
    It 'stops running tasks and deletes their directories' {
        $shared = [hashtable]::Synchronized(@{ Started = [System.Threading.ManualResetEventSlim]::new() })
        $caller = [powershell]::Create()
        $null = $caller.AddScript({
                param ($module, $shared)
                Import-Module $module
                TaskGraph { Task A { ($using:Shared).Path = $PWD.ProviderPath; ($using:Shared).Started.Set(); Start-Sleep 60 } } |
                    Invoke-TaskGraph -Progress None -Parameter @{ Shared = $shared }
            }).AddArgument((Get-Module bob).Path).AddArgument($shared)
        $null = $caller.BeginInvoke()
        $shared.Started.Wait(20000) | Should -BeTrue
        $watch = [System.Diagnostics.Stopwatch]::StartNew()
        $caller.Stop()
        $watch.Elapsed.TotalSeconds | Should -BeLessThan 15
        $shared.Path | Should -Not -Exist
        $caller.Dispose()
    }
}

Describe 'Display' {
    It 'writes plain lines' {
        $graph = TaskGraph { Task A { Write-Host 'hello' }; Task B { $null = $using:A; throw 'broken' }; Task C { $using:B } }
        $lines = $graph | Invoke-TaskGraph -Progress Plain -ErrorAction SilentlyContinue 6>&1 | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { "$_" }
        $lines[0] | Should -Be '#1 [A] START'
        $lines[1] | Should -Be '#1 [A] hello'
        $lines[2] | Should -Match '^#1 \[A\] DONE \d+\.\ds$'
        $lines[4] | Should -Match '^#2 \[B\] FAILED \d+\.\ds: broken$'
        $lines[5] | Should -Be '#3 [C] SKIPPED: a task failed'
    }

    It 'keeps each frame inside the window' {
        InModuleScope bob {
            $runs = foreach ($i in 1..30) {
                $result = [TaskResult]::new()
                $result.Status = $i -eq 20 ? 'Running' : ($i -lt 20 ? 'Succeeded' : 'Pending')
                $result.Log.Add("`e[31mred`e[0m`t" + 'x' * 100)
                [pscustomobject]@{ Number = $i; Task = @{ Name = "Task$i" }; Result = $result; Watch = [System.Diagnostics.Stopwatch]::new() }
            }
            foreach ($height in 4, 10, 32, 50) {
                $frame = @(Format-ProgressFrame -Run $runs -Elapsed 1 -Width 40 -Height $height)
                $frame.Count | Should -BeLessOrEqual $height
                $plain = $frame | ForEach-Object { [System.Management.Automation.Internal.StringDecorated]::new($_).ToString('PlainText') }
                ($plain | Measure-Object Length -Maximum).Maximum | Should -BeLessOrEqual 40
                $plain | Should -Contain ' > Task20'
            }
            $plain[0] | Should -Be '[19/30] 0.0s'
            $plain | Should -Contain ('     red ' + 'x' * 31)
        }
    }

    It 'shows a graph with its dependencies' {
        $text = TaskGraph { Task Version { 1 }; Task Pack { $using:Version } } | Out-String
        $text.Trim() -split '\r?\n' | Should -Be 'Version', 'Pack    <- Version'
    }

    It 'shows results as a table' {
        $result = TaskGraph { Task A { 'out' } } | Invoke-TaskGraph @quiet
        $result | Out-String | Should -Match 'A: Succeeded'
        $result.Tasks.Values | Out-String | Should -Match 'A\s+Succeeded\s+\d+\.\d\s+out'
    }
}
