BeforeAll {
    Import-Module "$PSScriptRoot/../../publish/bob" -Force
    Import-Module "$PSScriptRoot/../../publish/bob.builder" -Force

    # A project with one script module
    function New-Project {
        $root = (New-Item "$TestDrive/$([guid]::NewGuid().ToString('n'))" -ItemType Directory).FullName
        $files = @{
            'src/Greeter.psm1'               = '$script:Loaded = $true'
            'src/public/Get-Greeting.ps1'    = 'function Get-Greeting { Get-Text }'
            'src/private/Get-Text.ps1'       = 'function Get-Text { "Hello" }'
            'src/internal/data.txt'          = 'data'
            'src/en-US/about_Greeter.help.txt' = 'help'
            'README.md'                      = '# Greeter'
            'LICENSE'                        = 'license'
            'Changelog.md'                   = "# Changelog`n`n## 1.2`n`nNotes for 1.2`n`n## v1.2.3`n`n- Notes for 1.2.3`n`n## [1.1.0] - 2026-01-01`n`nOld notes"
            'test/Greeter.Tests.ps1'         = 'Describe Greeter { It works { Import-Module "$PSScriptRoot/../publish/Greeter" -Force; Get-Greeting | Should -Be Hello } }'
        }
        foreach ($file in $files.Keys) { $null = New-Item "$root/$file" -Value $files[$file] -Force }
        $root
    }

    $script:manifest = @{ GUID = '1b0c5a9e-6ab1-4b7c-9d0e-3f2f6f0c1a55'; Author = 'Me'; Description = 'Says hello.' }
}

Describe 'Assembling a module' {
    BeforeAll {
        $project = New-Project
        $common = @{ ProjectRoot = $project; Progress = 'None' }
        $settings = @{ Name = 'Greeter'; Manifest = $manifest; Files = @('src/missing.txt?', @{ 'src/en-US' = 'a', 'b/c' }) }
        $null = Invoke-ModuleBuild @common -Settings $settings -Version 1.2.3.4 -Changelog Changelog.md
        $module = "$project/publish/Greeter"
        $data = Import-PowerShellDataFile "$module/Greeter.psd1"
    }

    It 'copies the files of the module' {
        $files = Get-ChildItem $module -Recurse -File | ForEach-Object { [System.IO.Path]::GetRelativePath($module, $_.FullName).Replace('\', '/') }
        $files | Sort-Object | Should -Be (
            'a/en-US/about_Greeter.help.txt', 'b/c/en-US/about_Greeter.help.txt', 'Greeter.psd1', 'Greeter.psm1', 'internal/data.txt',
            'LICENSE', 'private/Get-Text.ps1', 'public/Get-Greeting.ps1', 'README.md' | Sort-Object)
    }

    It 'creates a manifest that exports the public functions' {
        $data.ModuleVersion | Should -Be '1.2.3.4'
        $data.RootModule | Should -Be 'Greeter.psm1'
        $data.FunctionsToExport | Should -Be 'Get-Greeting'
        $data.Description | Should -Be 'Says hello.'
        $data.PrivateData.PSData.ReleaseNotes | Should -Be '- Notes for 1.2.3'
    }

    It 'creates a module that loads its functions' {
        & (Get-Process -Id $PID).Path -NoProfile -Command "Import-Module '$module'; Get-Greeting; (Get-Command -Module Greeter).Name" | Should -Be 'Hello', 'Get-Greeting'
    }

    It 'replaces an older build' {
        $null = New-Item "$module/old.txt"
        $null = Invoke-ModuleBuild @common -Settings $settings
        "$module/old.txt" | Should -Not -Exist
        (Import-PowerShellDataFile "$module/Greeter.psd1").ModuleVersion | Should -Not -Be '1.2.3.4'
    }

    It 'uses a version of three parts for a prerelease' {
        $null = Invoke-ModuleBuild @common -Settings $settings -Version 1.2.3.4 -Prerelease beta1 -OutputPath pre
        $data = Import-PowerShellDataFile "$project/pre/Greeter/Greeter.psd1"
        $data.ModuleVersion | Should -Be '1.2.3'
        $data.PrivateData.PSData.Prerelease | Should -Be 'beta1'
    }

    It 'reads the version from version.json outside a git repository' {
        $versioned = New-Project
        Set-Content "$versioned/version.json" '{ "version": "1.2-beta" }'
        $null = Invoke-ModuleBuild -ProjectRoot $versioned -Progress None -Settings $settings
        (Import-PowerShellDataFile "$versioned/publish/Greeter/Greeter.psd1").ModuleVersion | Should -Be '1.2.0.0'
    }

    It 'uses an existing manifest' {
        New-ModuleManifest "$project/Greeter.psd1" -ModuleVersion 7.0 -RootModule Greeter.psm1
        $null = Invoke-ModuleBuild @common -Settings @{ Name = 'Greeter'; Manifest = 'Greeter.psd1' } -Version 1.2.3 -OutputPath own
        (Import-PowerShellDataFile "$project/own/Greeter/Greeter.psd1").ModuleVersion | Should -Be '7.0'
    }

    It 'fails if a file is missing' {
        { Invoke-ModuleBuild @common -Settings @{ Name = 'Greeter'; Files = 'nope.txt' } } | Should -Throw '*nope.txt*'
    }

    It 'publishes C# projects into the module' -Skip:(!(Get-Command dotnet -ErrorAction Ignore)) {
        $framework = "net$([Environment]::Version.Major).0"
        if (!((dotnet --list-sdks) -match "^$([Environment]::Version.Major)\.")) { $framework = 'netstandard2.0' }
        $null = New-Item "$project/src/cs/Lib.csproj" -Force -Value "<Project Sdk=`"Microsoft.NET.Sdk`"><PropertyGroup><TargetFramework>$framework</TargetFramework></PropertyGroup></Project>"
        $null = New-Item "$project/src/cs/Class.cs" -Value 'public class Hello { }'
        $null = Invoke-ModuleBuild @common -Settings @{ Name = 'Greeter'; DotNet = @{ Project = 'src/cs/Lib.csproj'; Destination = 'lib' } } -Version 1.2.3.4 -OutputPath cs
        Get-ChildItem "$project/cs/Greeter/lib" -Name | Should -Be 'Lib.dll'
        [System.Reflection.AssemblyName]::GetAssemblyName("$project/cs/Greeter/lib/Lib.dll").Version | Should -Be '1.2.3.4'
        "$project/src/cs/obj" | Should -Not -Exist
    }
}

Describe 'Release notes' {
    BeforeAll { $notes = @{ ProjectRoot = New-Project; Progress = 'None'; Settings = @{ Name = 'Greeter' }; Changelog = 'Changelog.md' } }

    It 'finds the section for <Version>' -ForEach @(
        @{ Version = '1.2.3.9'; Expected = '- Notes for 1.2.3' }
        @{ Version = '1.2.7'; Expected = 'Notes for 1.2' }
        @{ Version = '1.1.0'; Expected = 'Old notes' }
        @{ Version = '0.0'; Expected = $null }
    ) {
        Invoke-ModuleBuild Changelog @notes -Version $Version | Should -Be $Expected
    }

    It 'fails if there is no section' {
        { Invoke-ModuleBuild Changelog @notes -Version 3.0 } | Should -Throw "*needs a section '## 3.0'*"
    }
}

Describe 'Settings' {
    It 'rejects <Label>' -ForEach @(
        @{ Label = 'an unknown module setting'; Settings = @{ Name = 'A'; File = 'x' }; Message = "*'File' is not a module setting*" }
        @{ Label = 'a missing name'; Settings = @{ Path = 'x' }; Message = '*need a Name*' }
        @{ Label = 'a duplicate name'; Settings = @{ Name = 'A' }, @{ Name = 'a' }; Message = "*More than one module*" }
        @{ Label = 'an unknown DotNet setting'; Settings = @{ Name = 'A'; DotNet = @{ Projekt = 'x' } }; Message = "*'Projekt' is not a DotNet setting*" }
    ) {
        { Invoke-ModuleBuild -Settings $Settings -ProjectRoot $TestDrive -Progress None } | Should -Throw $Message
    }

    It 'rejects an unknown test setting' {
        { Invoke-ModuleBuild -Settings @{ Name = 'A' } -Test @{ Paths = 'x' } -ProjectRoot $TestDrive } | Should -Throw "*'Paths' is not a test setting*"
    }

    It 'uses the directory of the calling script as the project' {
        $project = New-Project
        $null = New-Item "$project/build.ps1" -Value 'Invoke-ModuleBuild -Settings @{ Name = "Greeter" } -Progress None'
        $null = & "$project/build.ps1"
        "$project/publish/Greeter/Greeter.psd1" | Should -Exist
    }
}

Describe 'Own tasks' {
    BeforeAll { $own = @{ ProjectRoot = New-Project; Progress = 'None'; Settings = @{ Name = 'Greeter' } } }

    It 'adds a task that uses the module and the version' {
        $result = Invoke-ModuleBuild Pack @own -Version 1.2.3.4 -Parameter @{ Suffix = 'zip' } -Tasks {
            Task Pack { "$(Split-Path $using:Module -Leaf).$(($using:Version).PackageVersion).$using:Suffix" }
        }
        ($result | Where-Object Name -EQ Pack).Output | Should -Be 'Greeter.1.2.3.zip'
        $result.Name | Should -Not -Contain 'Build'
    }

    It 'replaces a standard task' {
        $null = Invoke-ModuleBuild Build @own -Tasks { Task Prepare { 'made' > "$ProjectRoot/README.md" } }
        Get-Content "$($own.ProjectRoot)/publish/Greeter/README.md" | Should -Be 'made'
    }
}

Describe 'Testing a module' {
    BeforeAll {
        $project = New-Project
        $common = @{ ProjectRoot = $project; Progress = 'None'; Settings = @{ Name = 'Greeter' } }
    }

    It 'tests the assembled module, not the output directory' {
        $null = Invoke-ModuleBuild Test @common
        "$project/publish" | Should -Not -Exist
        ([xml](Get-Content "$project/testResults.xml")).'test-results'.total | Should -Be 1
    }

    It 'fails if a test fails, and keeps the results' {
        $null = New-Item "$project/bad/Bad.Tests.ps1" -Value 'Describe Bad { It fails { 1 | Should -Be 2 } }' -Force
        Remove-Item "$project/testResults.xml"
        { Invoke-ModuleBuild Test @common -Test @{ Path = 'bad' } } | Should -Throw '*tests failed*'
        "$project/testResults.xml" | Should -Exist
    }

    It 'can fail if a test is skipped' {
        $null = New-Item "$project/skip/Skip.Tests.ps1" -Value 'Describe Skip { It skips -Skip { } }' -Force
        $skip = @{ Test = @{ Path = 'skip' }; Tasks = {
                Task Strict { Import-Module $using:Builder; Invoke-ModuleTest -Build $using:BuildSettings -Module $using:Module -FailOnSkip }
            }
        }
        $null = Invoke-ModuleBuild Test @common @skip
        { Invoke-ModuleBuild Strict @common @skip } | Should -Throw '*tests failed*'
    }

    It 'runs the tests in Windows PowerShell' -Skip:(!$IsWindows) {
        $null = New-Item "$project/five/Five.Tests.ps1" -Value 'Describe Five { It works { $PSVersionTable.PSVersion.Major | Should -Be 5 } }' -Force
        # A changed module path hides the modules of the user from Windows PowerShell
        $path = $env:PSModulePath
        $env:PSModulePath = "$project$([System.IO.Path]::PathSeparator)$path"
        try { $result = Invoke-ModuleBuild Test @common -Test @{ Path = 'five' } -TestShell powershell }
        finally { $env:PSModulePath = $path }
        ($result | Where-Object Name -EQ Test).Status | Should -Be 'Succeeded'
    }

    It 'runs files in parallel, with more files and environment variables' {
        $null = New-Item "$project/many/data/value.txt" -Value 'v' -Force
        foreach ($name in 'A', 'B') {
            $null = New-Item "$project/many/$name.Tests.ps1" -Value @'
Describe Many { It works { Import-Module $env:GREETER -Force; Get-Greeting | Should -Be Hello; Get-Content "$PSScriptRoot/../README.md" | Should -Be '# Greeter' } }
'@
        }
        $test = @{ Path = 'many'; Include = 'README.md'; Parallel = 2; Environment = @{ GREETER = '{Output}/Greeter/Greeter.psd1' } }
        $result = Invoke-ModuleBuild Test @common -Test $test
        ($result | Where-Object Name -EQ Test).Log | Should -Contain 'All 2 test files passed.'

        $null = New-Item "$project/many/C.Tests.ps1" -Value 'Describe C { It fails { throw "no" } }'
        $common.Progress = 'Plain'
        $log = & {
            try { Invoke-ModuleBuild Test @common -Test $test } catch { "caught $_" }
        } 6>&1 | Out-String
        $common.Progress = 'None'
        $log | Should -Match 'caught .*Tests failed in: C\.Tests\.ps1'
        $log | Should -Match 'RuntimeException: no|\[-\] fails'
    }
}

Describe 'Prebuilt modules' {
    BeforeAll {
        $project = New-Project
        $common = @{ ProjectRoot = $project; Progress = 'None'; Settings = @{ Name = 'Greeter' } }
    }

    It 'fails if there is no build' {
        { Invoke-ModuleBuild Test -Prebuilt @common } | Should -Throw '*There is no built module*'
    }

    It 'tests the module in the output directory' {
        $null = Invoke-ModuleBuild Build @common
        Set-Content "$project/publish/Greeter/private/Get-Text.ps1" 'function Get-Text { "Changed" }'
        { Invoke-ModuleBuild Test -Prebuilt @common } | Should -Throw '*tests failed*'
        $null = Invoke-ModuleBuild Test @common
    }

    It 'cannot build or clean' {
        { Invoke-ModuleBuild Build -Prebuilt @common } | Should -Throw "*no task named 'Build'*"
        "$project/publish/Greeter" | Should -Exist
    }
}

Describe 'Publishing' {
    BeforeAll {
        $project = New-Project
        $common = @{ ProjectRoot = $project; Settings = @{ Name = 'Greeter' } }
        $null = Invoke-ModuleBuild Build @common -Progress None

        # Found before the real command, so that nothing is published
        $null = New-Item "$project/fake/FakePublish/FakePublish.psm1" -Force -Value @'
function Publish-Module {
    param ($Path, $Repository, $NuGetApiKey)
    Write-Host "to $Repository, length $($NuGetApiKey.Length), key $NuGetApiKey"
    if ($Repository -eq 'Broken') { throw "rejected $NuGetApiKey" }
}
'@
        New-ModuleManifest "$project/fake/FakePublish/FakePublish.psd1" -RootModule FakePublish.psm1 -FunctionsToExport Publish-Module

        $saved = @{}
        foreach ($name in 'PSModulePath', 'PSPublishApiKey', 'PSPublishRepo') { $saved[$name] = [Environment]::GetEnvironmentVariable($name) }
        $env:PSModulePath = "$project/fake" + [System.IO.Path]::PathSeparator + $env:PSModulePath
    }

    BeforeEach {
        $env:PSPublishApiKey = 'key-12345'
        $env:PSPublishRepo = 'Fake'
    }

    AfterAll { foreach ($name in $saved.Keys) { [Environment]::SetEnvironmentVariable($name, $saved[$name]) } }

    It 'passes the key to the command, but hides it in the log' {
        $result = Invoke-ModuleBuild Publish -Prebuilt @common -Progress None
        ($result | Where-Object Name -EQ Publish).Log | Should -Contain 'to Fake, length 9, key ***'
    }

    It 'hides the key in errors' {
        $env:PSPublishRepo = 'Broken'
        $log = & { try { Invoke-ModuleBuild Publish -Prebuilt @common -Progress Plain } catch { "caught $_" } } 6>&1 | Out-String
        $log | Should -Match 'caught .*rejected \*\*\*'
        $log | Should -Not -Match 'key-12345'
    }

    It 'hides the key in the log of other tasks' {
        $result = Invoke-ModuleBuild Show @common -Progress None -Tasks { Task Show { Write-Host "key $env:PSPublishApiKey" } }
        $result.Log | Should -BeExactly 'key ***'
    }

    It 'uses the environment variable if a task of your own gives no key' {
        $result = Invoke-ModuleBuild Release -Prebuilt @common -Progress None -Tasks {
            Task Release { Import-Module $using:Builder; Publish-BuiltModule -Module $using:Module }
        }
        ($result | Where-Object Name -EQ Release).Log | Should -Contain 'to Fake, length 9, key ***'
    }

    It 'fails before anything runs if there is no key' {
        $env:PSPublishApiKey = $null
        { Invoke-ModuleBuild Publish -Prebuilt @common -Progress None } | Should -Throw '*Set the environment variable PSPublishApiKey*'
    }
}

Describe 'Several modules' {
    It 'builds and tests them together' {
        $project = New-Project
        $null = New-Item "$project/plugins/Loud/src/public/Get-Loud.ps1" -Force -Value 'function Get-Loud { (Get-Greeting).ToUpper() }'
        $null = New-Item "$project/plugins/Loud/src/Loud.psm1"
        $null = New-Item "$project/plugins/Loud/test/Loud.Tests.ps1" -Force -Value 'Describe Loud { It works { Import-Module Loud; Get-Loud | Should -Be HELLO } }'
        $settings = @{ Name = 'Greeter' }, @{ Name = 'Loud'; Path = 'plugins/Loud'; Manifest = @{ RequiredModules = 'Greeter' } }
        $result = Invoke-ModuleBuild Build, Test -Settings $settings -ProjectRoot $project -Progress None
        Get-ChildItem "$project/publish" -Name | Should -Be 'Greeter', 'Loud'
        "$project/publish/Loud/LICENSE" | Should -Exist
        ($result | Where-Object Name -EQ Test).Status | Should -Be 'Succeeded'
    }
}
