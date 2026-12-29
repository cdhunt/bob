#Requires -Module bob

# Packages the source of bob into output/. Run ./build.ps1 build first, then:
#   Import-Module ./publish/bob; ./samples/build.ps1
param (
    [string[]] $Target,
    [string] $Configuration = 'Release',
    [int] $MaxLines = 5000,
    [string] $Progress = 'Auto'
)

$graph = TaskGraph -ProjectRoot (Split-Path $PSScriptRoot) {
    Task Version { '1.2.3' }

    Task Source {
        Import-TaskItem ./src
        Get-Item ./src
    }

    # Lint and Lines only need Source, so they run at the same time
    Task Lint {
        $files = Get-ChildItem $using:Source -Recurse -Filter *.ps1
        foreach ($file in $files) {
            Write-Host "Checking $($file.Name)"
            $errors = $null
            $null = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$errors)
            if ($errors) { throw "$($file.Name): $($errors[0].Message)" }
        }
    }

    Task Lines {
        Get-ChildItem $using:Source -Recurse -File | Get-Content | Measure-Object -Line | ForEach-Object Lines
    }

    # Lint has no output to refer to
    Task Pack -DependsOn Lint {
        $name = "bob.$using:Version-$using:Configuration.zip"
        Compress-Archive "$using:Source/*" $name
        Write-Host "Packed $using:Lines lines"
        Export-TaskItem $name ./output -PassThru
    }

    # The condition is checked at run time, after Lines has finished
    Task Warn -If { $using:Lines -gt $using:MaxLines } {
        Write-Warning "The source has $using:Lines lines"
    }
}

$invoke = @{ Parameter = @{ Configuration = $Configuration; MaxLines = $MaxLines }; Progress = $Progress }
if ($Target) { $invoke.Target = $Target }
$graph | Invoke-TaskGraph @invoke -ErrorAction Stop
