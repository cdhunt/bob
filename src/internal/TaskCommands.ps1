# Start-GraphTask adds these functions to the runspace of each task. They are not commands of the module.
# $BobContext is a hashtable with Task, ProjectRoot, Directory and Export.

<#
.SYNOPSIS
    Copies files or directories from the project to the directory of the task.
.PARAMETER Path
    Paths relative to the project root. Wildcards are allowed. '.' copies everything in the project root.
.PARAMETER Destination
    The directory to copy to. The default is the current directory of the task.
.PARAMETER PassThru
    Returns the copied items.
#>
function Import-TaskItem {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory, Position = 0)]
        [string[]]
        $Path,

        [Parameter(Position = 1)]
        [string]
        $Destination = '.',

        [switch]
        $PassThru
    )

    $root = $BobContext.ProjectRoot
    $target = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($Destination)

    foreach ($entry in $Path) {
        $pattern = if ([System.IO.Path]::IsPathRooted($entry)) { $entry }
        else { [System.IO.Path]::Combine([WildcardPattern]::Escape($root), $entry) }

        $items = @(Get-Item -Path $pattern -Force -ErrorAction Stop)
        if (!$items) { throw "Nothing in the project matches '$entry'." }

        foreach ($item in $items) {
            $isRoot = $item.FullName.TrimEnd('\', '/') -eq $root.TrimEnd('\', '/')
            $sources = $isRoot ? @(Get-ChildItem -LiteralPath $item.FullName -Force) : @($item)
            $null = New-Item -Path $target -ItemType Directory -Force
            foreach ($source in $sources) {
                Copy-Item -LiteralPath $source.FullName -Destination $target -Recurse -Force -ErrorAction Stop
                if ($PassThru) { Get-Item -LiteralPath (Join-Path $target $source.Name) -Force }
            }
        }
    }
}

<#
.SYNOPSIS
    Copies files or directories from the task to the project.
.DESCRIPTION
    Replaces files that are already in the project. It fails if another task of the same run has exported the same
    file.
.PARAMETER Path
    Paths relative to the current directory of the task. Wildcards are allowed.
.PARAMETER Destination
    The directory to copy to, relative to the project root. The default is the project root.
.PARAMETER PassThru
    Returns the copied items.
#>
function Export-TaskItem {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory, Position = 0)]
        [string[]]
        $Path,

        [Parameter(Position = 1)]
        [string]
        $Destination = '.',

        [switch]
        $PassThru
    )

    $target = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($BobContext.ProjectRoot, $Destination))

    $sources = foreach ($entry in $Path) {
        $items = @(Get-Item -Path $entry -Force -ErrorAction Stop)
        if (!$items) { throw "Nothing in the task directory matches '$entry'." }
        foreach ($item in $items) {
            $isRoot = $item.FullName.TrimEnd('\', '/') -eq $BobContext.Directory.TrimEnd('\', '/')
            $isRoot ? (Get-ChildItem -LiteralPath $item.FullName -Force) : $item
        }
    }

    # Claim every file before copying any of them
    foreach ($source in $sources) {
        $parent = Split-Path -Path $source.FullName -Parent
        $files = $source.PSIsContainer ? @(Get-ChildItem -LiteralPath $source.FullName -Recurse -File -Force) : @($source)
        foreach ($file in $files) {
            $relative = [System.IO.Path]::GetRelativePath($parent, $file.FullName)
            $final = [System.IO.Path]::GetFullPath([System.IO.Path]::Combine($target, $relative))
            $owner = $BobContext.Export.GetOrAdd($final, [string]$BobContext.Task)
            if ($owner -ne $BobContext.Task) { throw "Task '$owner' already exported '$final'." }
        }
    }

    $null = New-Item -Path $target -ItemType Directory -Force
    foreach ($source in $sources) {
        Copy-Item -LiteralPath $source.FullName -Destination $target -Recurse -Force -ErrorAction Stop
        if ($PassThru) { Get-Item -LiteralPath (Join-Path $target $source.Name) -Force }
    }
}
