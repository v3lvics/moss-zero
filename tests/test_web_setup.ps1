$ErrorActionPreference = 'Stop'
$commands = [ordered]@{}
. (Join-Path $PSScriptRoot '..\modules\Web.ps1')

function Write-Result($message) {}
function Assert-Moss($condition, $message) {
    if (-not $condition) { throw $message }
}

# Verify the argument layout and URL normalization without network access.
$uri = ConvertTo-MossWebUri 'example.com/#test'
Assert-Moss ($uri.AbsoluteUri -eq 'https://example.com/') 'URL normalization failed'
$argsList = @(Get-MossWebArguments $uri 'C:\Test Folder\Stage' @('example.com'))
Assert-Moss ($argsList -contains '--directory-prefix=C:\Test Folder\Stage') 'Destination argument was split'
Assert-Moss ($argsList -notcontains '--span-hosts') 'Unexpected cross-host crawling'

# Reproduce an installed portable package without a WinGet alias or current PATH entry.
# The workflow provides a real wget.exe, copied to an isolated fake WinGet package root.
$realWget = Get-Command wget.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
$realWgetPath = if ($realWget) { $realWget.Source }
if ($env:ChocolateyInstall) {
    $chocoPackage = Join-Path $env:ChocolateyInstall 'lib\wget'
    if (Test-Path -LiteralPath $chocoPackage) {
        $packageExe = Get-ChildItem -LiteralPath $chocoPackage -Filter wget.exe -File -Recurse | Select-Object -First 1
        if ($packageExe) { $realWgetPath = $packageExe.FullName }
    }
}
if ($realWgetPath) {
    $oldLocal = $env:LOCALAPPDATA
    $oldPath = $env:Path
    $fixture = Join-Path ([IO.Path]::GetTempPath()) ('moss-wget-' + [Guid]::NewGuid().ToString('N'))
    try {
        $package = Join-Path $fixture 'Microsoft\WinGet\Packages\JernejSimoncic.Wget_Microsoft.Winget.Source_8wekyb3d8bbwe'
        $null = [IO.Directory]::CreateDirectory($package)
        $expected = Join-Path $package 'wget.exe'
        Copy-Item -LiteralPath $realWgetPath -Destination $expected
        $env:LOCALAPPDATA = $fixture
        $env:Path = ''
        Assert-Moss (@(Get-MossWebCandidates) -contains $expected) 'Missing direct portable package candidate'
        # Narrow the probe to the fixture so other Wget installations cannot mask a failure.
        $originalCandidates = (Get-Command Get-MossWebCandidates).ScriptBlock
        function Get-MossWebCandidates { $expected }
        try {
            Assert-Moss ((Find-MossWebBackend) -eq $expected) 'Portable executable could not be located/validated without PATH'
        }
        finally { Set-Item Function:\Get-MossWebCandidates $originalCandidates }
    }
    finally {
        $env:LOCALAPPDATA = $oldLocal
        $env:Path = $oldPath
        Remove-Item -LiteralPath $fixture -Recurse -Force
    }
}
else { throw 'Real wget.exe is required for the portable-package regression test.' }

# Isolate automatic dependency provisioning from the real OS/package manager.
$script:backendFound = $false
$script:installCalls = 0
$script:installArguments = @()
function Find-MossWebBackend {
    if ($script:backendFound) { 'C:\Mock\wget.exe' }
}
function Get-Command {
    param($Name, $CommandType, $ErrorAction)
    if ($Name -eq 'winget.exe') { [pscustomobject]@{ Source = 'Invoke-MockWinget' } }
}
function Invoke-MockWinget {
    $script:installCalls++
    $script:installArguments = @($args)
    $script:backendFound = $true
    $global:LASTEXITCODE = 0
}
$failed = $false
try { $null = Get-MossWebBackend } catch { $failed = $true }
Assert-Moss $failed 'Read-only doctor should report missing backend'
Assert-Moss ($script:installCalls -eq 0) 'Read-only doctor installed software'
$backend = Get-MossWebBackend -Install
Assert-Moss ($backend -eq 'C:\Mock\wget.exe') 'First use did not resolve installed backend'
Assert-Moss ($script:installCalls -eq 1) 'Expected exactly one installation'
Assert-Moss ($script:installArguments -contains 'JernejSimoncic.Wget') 'Incorrect package identifier'
Assert-Moss ($script:installArguments -contains '--scope') 'Missing user scope'
Assert-Moss ($script:installArguments -contains 'user') 'Missing user scope value'
$null = Get-MossWebBackend -Install
Assert-Moss ($script:installCalls -eq 1) 'Repeated use should not reinstall'
Write-Host 'Web setup checks passed.'
