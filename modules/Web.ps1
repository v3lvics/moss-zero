# GNU Wget is provisioned on demand for web mirror only.
function Find-MossWebBackend {
    $candidates = @()
    $exe = Get-Command wget.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($exe) { $candidates += $exe.Source }
    if ($env:LOCALAPPDATA) {
        $candidates += (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Links\wget.exe')
    }
    if ($env:ProgramFiles) {
        $candidates += (Join-Path $env:ProgramFiles 'WinGet\Links\wget.exe')
    }
    foreach ($candidate in ($candidates | Select-Object -Unique)) {
        if (-not [IO.File]::Exists($candidate)) { continue }
        try {
            $version = @(& $candidate '--no-config' '--version' 2>$null)
            if ($LASTEXITCODE -eq 0 -and $version.Count -and $version[0] -match '^GNU Wget\s+1\.') {
                return $candidate
            }
        }
        catch { continue }
    }
}

function Get-MossWebBackend([switch]$Install) {
    $backend = Find-MossWebBackend
    if ($backend) { return $backend }
    if (-not $Install) {
        throw 'GNU Wget is not installed. Run web mirror to set it up automatically.'
    }
    $winget = Get-Command winget.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if (-not $winget) {
        throw 'Automatic setup requires Windows App Installer (WinGet). Install or repair App Installer, then retry web mirror.'
    }
    Write-Result 'Setting up GNU Wget with Windows Package Manager (one-time, user scope)...'
    $ErrorActionPreference = 'Continue'
    & $winget.Source install --id JernejSimoncic.Wget --exact --source winget --scope user --silent --disable-interactivity --accept-package-agreements --accept-source-agreements 2>&1 |
        ForEach-Object { Write-Result ([string]$_) }
    $code = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    # Portable WinGet links are checked directly, even before CMD receives the new PATH.
    $backend = Find-MossWebBackend
    if (-not $backend) {
        throw ('GNU Wget setup did not produce a usable executable (WinGet exit ' + $code + '). Check the setup output and retry.')
    }
    Write-Result 'GNU Wget is ready.'
    $backend
}

function ConvertTo-MossWebUri([string]$value) {
    $value = $value.Trim()
    if ($value -notmatch '^[a-zA-Z][a-zA-Z0-9+.-]*://') { $value = 'https://' + $value }
    $uri = $null
    if (-not [Uri]::TryCreate($value, [UriKind]::Absolute, [ref]$uri) -or
        $uri.Scheme -notin @('http','https') -or -not $uri.Host -or $uri.UserInfo) {
        throw 'Enter an HTTP or HTTPS website URL without embedded credentials.'
    }
    $builder = New-Object System.UriBuilder -ArgumentList $uri
    $builder.Fragment = ''
    $builder.Uri
}

function Get-MossWebDomains([Uri]$uri, [string]$additional) {
    $domains = @($uri.IdnHost)
    if ($additional) {
        foreach ($hostName in ($additional -split ',')) {
            $hostName = $hostName.Trim()
            if ($hostName -notmatch '^[a-zA-Z0-9](?:[a-zA-Z0-9.-]*[a-zA-Z0-9])?$' -or
                $hostName -notmatch '\.' -or $hostName -match '\.\.') {
                throw 'Extra asset domains must be comma-separated hostnames, without URLs or wildcards.'
            }
            $domains += $hostName.ToLowerInvariant()
        }
    }
    @($domains | Select-Object -Unique)
}

function Get-MossWebArguments([Uri]$uri, [string]$stage, [string[]]$domains) {
    $argsList = @(
        '--no-config', '--recursive', '--level=inf', '--page-requisites',
        '--convert-links', '--adjust-extension', '--restrict-file-names=windows',
        '--execute=robots=on', '--no-netrc', '--no-cookies', '--no-hsts',
        '--wait=1', '--timeout=20', '--tries=2', '--max-redirect=10',
        '--quota=1g', '--limit-rate=2m', '--no-verbose',
        ('--directory-prefix=' + $stage)
    )
    if ($uri.Scheme -eq 'https') { $argsList += '--https-only' }
    if ($domains.Count -gt 1) {
        $argsList += '--span-hosts'
        $argsList += '--domains=' + ($domains -join ',')
    }
    $argsList += '--'
    $argsList += $uri.AbsoluteUri
    $argsList
}

function Resolve-MossWebDestination([Uri]$uri, [string]$destination) {
    $destination = $destination.Trim()
    if ($destination.StartsWith('"') -and $destination.EndsWith('"')) {
        $destination = $destination.Substring(1, $destination.Length - 2)
    }
    if ([string]::IsNullOrWhiteSpace($destination) -or $destination.IndexOf('"') -ge 0) {
        throw 'Enter a destination ZIP file, new folder, or existing parent directory.'
    }
    $path = [IO.Path]::GetFullPath($destination)
    if ([IO.Directory]::Exists($path)) {
        $name = $uri.IdnHost -replace '[^a-zA-Z0-9.-]', '_'
        $path = Join-Path $path ('website-' + $name + '.zip')
    }
    if ([IO.File]::Exists($path) -or [IO.Directory]::Exists($path)) {
        throw 'Destination already exists. Choose a new name; Moss Zero will not overwrite it.'
    }
    $path
}

function Invoke-MossWebMirror([string]$line) {
    $additional = ''
    if ([string]::IsNullOrWhiteSpace($line)) {
        $source = Read-Moss 'Website domain or URL: '
        if (-not $source) { return }
        $destination = Read-Moss 'Save to (ZIP, new folder or existing parent): '
        if (-not $destination) { return }
        $additional = Read-Moss 'Extra asset domains (comma-separated, Enter for none): '
    }
    else {
        $parts = $line.Trim() -split '\s+', 2
        $source = $parts[0]
        $destination = $parts[1]
        if (-not $destination) { $destination = Read-Moss 'Save to (ZIP, new folder or existing parent): ' }
        if (-not $destination) { return }
    }
    $uri = ConvertTo-MossWebUri $source
    $domains = @(Get-MossWebDomains $uri $additional)
    $output = Resolve-MossWebDestination $uri $destination
    $zip = [IO.Path]::GetExtension($output) -ieq '.zip'
    Write-Section 'Website mirror'
    Write-Result ('Source: ' + $uri.AbsoluteUri)
    Write-Result ('Save to: ' + $output)
    Write-Result ('Format: ' + $(if ($zip) { 'ZIP' } else { 'Folder' }))
    Write-Result ('Crawl scope: ' + ($domains -join ', ') + ' (ordinary redirects may leave scope)')
    Write-Result 'Public reachable pages and assets only. Robots rules apply. Dynamic/server features are not cloned.'
    Write-Result 'One-second wait; 1 GiB approximate retrieval quota (the last file may exceed it).'
    Write-Result 'GNU Wget will be installed automatically if missing.'
    if (-not (Confirm-Moss 'Start authorized website download?')) { return }
    $backend = Get-MossWebBackend -Install

    $parent = [IO.Path]::GetDirectoryName($output)
    $null = [IO.Directory]::CreateDirectory($parent)
    $stage = Join-Path $parent ('.moss-web-' + [Guid]::NewGuid().ToString('N'))
    $temporaryZip = $stage + '.zip'
    $null = [IO.Directory]::CreateDirectory($stage)
    $published = $false
    try {
        $wgetArgs = @(Get-MossWebArguments $uri $stage $domains)
        Write-Result ('Working folder: ' + $stage)
        Write-Result 'Downloading and converting links. Ctrl+C interrupts the crawl; working files may remain.'
        # Wget writes normal progress to stderr; do not treat each progress line as a terminating error.
        $ErrorActionPreference = 'Continue'
        & $backend @wgetArgs 2>&1 | ForEach-Object { Write-Result ([string]$_) }
        $code = $LASTEXITCODE
        $ErrorActionPreference = 'Stop'
        $files = @(Get-ChildItem -LiteralPath $stage -File -Recurse -Force)
        if ($code -ne 0 -or -not $files.Count) {
            throw ('Crawl incomplete or empty (Wget exit ' + $code + '). No final archive was published.')
        }
        # Wget may return success when a quota is reached; conservatively flag the threshold.
        $bytes = ($files | Measure-Object -Property Length -Sum).Sum
        if ($bytes -ge 1GB) { throw 'Retrieval quota may have been reached; partial files retained without publishing a final archive.' }
        if ($zip) {
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            [IO.Compression.ZipFile]::CreateFromDirectory($stage, $temporaryZip)
            [IO.File]::Move($temporaryZip, $output)
        }
        else { [IO.Directory]::Move($stage, $output) }
        $published = $true
        Write-Section 'Mirror saved'
        Write-Result ('Files: ' + $files.Count)
        Write-Result ('Saved to: ' + $output)
        Write-Result 'Open the downloaded HTML inside its host directory. Extract ZIPs before browsing.'
        Write-Result 'Skipped, undiscovered and live-server resources may still be missing or online.'
    }
    finally {
        if ([IO.File]::Exists($temporaryZip)) { [IO.File]::Delete($temporaryZip) }
        if ($published -and $zip -and [IO.Directory]::Exists($stage)) {
            try { [IO.Directory]::Delete($stage, $true) }
            catch { Write-Result ('Archive saved; could not remove working folder: ' + $stage) }
        }
        elseif (-not $published -and [IO.Directory]::Exists($stage)) {
            Write-Result ('Partial download retained at: ' + $stage)
        }
    }
}

$webCommands = [ordered]@{
    mirror = @{
        Usage = 'web mirror [url] [destination]'
        Description = 'Recursively save a public website as ZIP or folder'
        Run = { param($argument) Invoke-MossWebMirror $argument }
    }
    doctor = @{
        Usage = 'web doctor'
        Description = 'Check whether GNU Wget is available'
        Run = { Write-Result ('GNU Wget ready: ' + (Get-MossWebBackend)) }
    }
}
$commands['web'] = @{
    Usage = 'web <command>'
    Description = 'Website archiving tools'
    Run = { param($argument) Invoke-Module $webCommands $argument }
}
