<#
.SYNOPSIS
    Replaces the secrets of a graph run in a text with ***.
.DESCRIPTION
    Invoke-TaskGraph hides secrets in logs and errors, but it does not change the output of tasks, because other
    tasks need it. Use this command before you print or save that output.

    The secrets are the SecureString and PSCredential objects in the parameters and in the output of the tasks. The
    command also hides them in Base64 and URL encoding. It cannot find a secret that was changed in another way.
.PARAMETER Result
    The result of Invoke-TaskGraph.
.PARAMETER Text
    The text to change.
.EXAMPLE
    $result = $graph | Invoke-TaskGraph -Parameter @{ ApiKey = $secureString }
    $result.Tasks.Deploy.Output | Out-String | Hide-TaskSecret $result | Set-Content deploy.txt
.INPUTS
    System.String
.OUTPUTS
    System.String
#>
function Hide-TaskSecret {
    [CmdletBinding()]
    [OutputType([string])]
    param (
        [Parameter(Mandatory, Position = 0)]
        [TaskGraphResult]
        $Result,

        [Parameter(Mandatory, Position = 1, ValueFromPipeline)]
        [AllowEmptyString()]
        [string]
        $Text
    )

    begin { $secretText = @(Get-SecretText -Secret $Result.Secrets) }
    process { Hide-SecretText -Text $Text -SecretText $secretText }
}
