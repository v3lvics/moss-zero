$securityCommands = [ordered]@{
    hash = @{ Usage = 'sec hash <file>'; Description = 'Calculate a local file SHA-256 hash'; Run = {
        param($argument)
        if ([string]::IsNullOrWhiteSpace($argument)) { throw 'Usage: sec hash <file>' }
        $path = $argument.Trim()
        if ($path.Length -ge 2 -and $path.StartsWith('"') -and $path.EndsWith('"')) {
            $path = $path.Substring(1, $path.Length - 2)
        }
        $file = Get-Item -LiteralPath $path
        if ($file -isnot [IO.FileInfo]) { throw 'Choose a local file to hash.' }
        $hash = Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256
        Write-Result "SHA256 $($hash.Hash)"
    } }
}
$commands['sec'] = @{ Usage = 'sec help'; Description = 'Local security utilities'; Run = {
    param($argument)
    Invoke-Module $securityCommands $argument
} }
