# Returns the error record itself, or a copy without the secrets if it contains any. The copy has no original
# exception and no target object, because these can contain the secret too.
function Hide-ErrorSecret {
    param (
        [System.Management.Automation.ErrorRecord]$ErrorRecord,
        [object[]]$Secret
    )

    $secretText = @(Get-SecretText -Secret $Secret)
    if (!$secretText) { return $ErrorRecord }

    # The text of an exception includes its inner exceptions. The error ID of a thrown string is that string.
    $text = "$($ErrorRecord.Exception)", "$($ErrorRecord.ErrorDetails)", "$($ErrorRecord.TargetObject)",
        $ErrorRecord.FullyQualifiedErrorId, $ErrorRecord.Exception.Message -join "`n"
    if ((Hide-SecretText -Text $text -SecretText $secretText) -ceq $text) { return $ErrorRecord }

    $message = Hide-SecretText -Text $ErrorRecord.Exception.Message -SecretText $secretText
    $id = Hide-SecretText -Text $ErrorRecord.FullyQualifiedErrorId -SecretText $secretText
    $copy = [System.Management.Automation.ErrorRecord]::new(
        [System.Management.Automation.RuntimeException]::new($message), $id, $ErrorRecord.CategoryInfo.Category, $null)
    $copy.CategoryInfo.Reason = $ErrorRecord.CategoryInfo.Reason
    if ($ErrorRecord.ErrorDetails) {
        $copy.ErrorDetails = Hide-SecretText -Text $ErrorRecord.ErrorDetails.Message -SecretText $secretText
    }
    # Get-TaskErrorLocation needs the stack trace. The property itself is read-only.
    $copy | Add-Member -NotePropertyName ScriptStackTrace -NotePropertyValue $ErrorRecord.ScriptStackTrace -Force
    $copy
}
