# Decrypts secrets from Find-Secret, and returns the texts to hide: the secret and its common encodings, longest first.
# Do not store the result. Call this only when there is text to check, so that plain text exists for a short time.
function Get-SecretText {
    param ([object[]]$Secret)

    $texts = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($item in $Secret) {
        $plain = [System.Net.NetworkCredential]::new('', $item.Password).Password
        if ([string]::IsNullOrWhiteSpace($plain)) { continue }

        $null = $texts.Add($plain)
        $null = $texts.Add([uri]::EscapeDataString($plain))
        $null = $texts.Add([Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes($plain)))
        # The header of HTTP basic authentication
        if ($item.UserName) {
            $null = $texts.Add([Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes("$($item.UserName):$plain")))
        }

        # Native commands write a secret such as a private key line by line. Short lines, such as a brace, would
        # hide too much other text.
        $lines = @($plain -split '\r?\n')
        if ($lines.Count -gt 1) {
            foreach ($line in $lines.Trim()) { if ($line.Length -ge 8) { $null = $texts.Add($line) } }
        }
    }
    $texts | Sort-Object Length -Descending
}
