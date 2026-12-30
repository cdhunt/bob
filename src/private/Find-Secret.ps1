# Finds the SecureString and PSCredential objects in a value, also inside arrays, dictionaries and custom objects.
# Returns copies, because a task can dispose its own object. Nothing is decrypted here.
function Find-Secret {
    param ([object]$Value)

    $level = [System.Collections.Generic.List[object]]::new()
    $level.Add($Value)
    # The limit also ends the search if objects refer to each other
    for ($depth = 0; $depth -lt 5 -and $level.Count; $depth++) {
        $next = [System.Collections.Generic.List[object]]::new()
        foreach ($item in $level) {
            if ($null -eq $item -or $item -is [string] -or $item -is [ValueType]) { continue }
            # Another task can change or dispose a shared object at the same time. That must not end the run.
            try {
                if ($item -is [securestring]) {
                    [pscustomobject]@{ UserName = ''; Password = $item.Copy() }
                }
                elseif ($item -is [pscredential]) {
                    if ($item.Password) { [pscustomobject]@{ UserName = $item.UserName; Password = $item.Password.Copy() } }
                }
                elseif ($item -is [System.Collections.IDictionary]) {
                    foreach ($child in $item.get_Values()) { $next.Add($child) }
                }
                elseif ($item -is [System.Collections.IList]) {
                    # Do not walk through large arrays of bytes or text
                    $type = $item.GetType().GetElementType()
                    if ($type -and ($type.IsValueType -or $type -eq [string])) { continue }
                    foreach ($child in $item) { $next.Add($child) }
                }
                elseif ($item -is [System.Management.Automation.PSCustomObject]) {
                    foreach ($property in $item.psobject.Properties) {
                        if ($property.MemberType -eq 'NoteProperty') { $next.Add($property.Value) }
                    }
                }
            }
            catch { $null = $_ }
        }
        $level = $next
    }
}
