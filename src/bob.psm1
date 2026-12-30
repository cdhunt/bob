# These classes only hold data. Tasks run in other runspaces, and calling a PowerShell class method from
# there would have to wait for the runspace that created the class.

enum GraphTaskStatus {
    Pending
    Running
    Succeeded
    Failed
    Skipped
}

class GraphTask {
    [string] $Name
    [string[]] $DependsOn = @()
    # Decides at run time whether the task runs
    [scriptblock] $Condition
    [scriptblock] $ScriptBlock
    hidden [object[]] $References = @()
    # The names from -DependsOn. DependsOn has these and the references.
    hidden [string[]] $ExplicitDependencies = @()
}

class TaskGraph {
    [string] $ProjectRoot
    [System.Collections.Specialized.OrderedDictionary] $Tasks
}

class TaskResult {
    [string] $Name
    [GraphTaskStatus] $Status = [GraphTaskStatus]::Pending
    # Why the task was skipped
    [string] $SkipReason
    [object] $Output
    [timespan] $Duration
    [System.Management.Automation.ErrorRecord] $ErrorRecord
    [System.Collections.Generic.List[string]] $Log = [System.Collections.Generic.List[string]]::new()
}

class TaskGraphResult {
    [bool] $Success
    [timespan] $Duration
    # Only set when the task directories are kept
    [string] $Workspace
    [System.Collections.Specialized.OrderedDictionary] $Tasks
    # From Find-Secret, for Hide-TaskSecret. The passwords are secure strings.
    hidden [object[]] $Secrets = @()
}

# build.ps1 adds the lines that load the functions
