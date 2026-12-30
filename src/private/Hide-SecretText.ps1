# Replaces each text from Get-SecretText with ***.
function Hide-SecretText {
    param (
        [string]$Text,
        [string[]]$SecretText
    )

    foreach ($item in $SecretText) { $Text = $Text.Replace($item, '***', [StringComparison]::Ordinal) }
    $Text
}
