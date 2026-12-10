# GNU Wget is provisioned on demand for web mirror only.
function Get-MossWebCandidates {
    $roots = @()
    if ($env:LOCALAPPDATA) {
        $base = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet'
        $roots += (Join-Path $base 'Packages')
        Join-Path $base 'Links\wget.exe'
        Join-Path $base 'Links\wget'
    }
    foreach ($programFiles in @($env:ProgramFiles, [Environment]::GetEnvironmentVariable('ProgramFiles(x86)'), $env:ProgramW6432)) {
        if (-not $programFiles) { continue }
        $base = Join-Path $programFiles 'WinGet'
        $roots += (Join-Path $base 'Packages')
        Join-Path $base 'Links\wget.exe'
        Join-Path $base 'Links\wget'
    }
    # WinGet records portable installations in Add/Remove Programs, including custom locations.
    foreach ($key in @('HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall')) {
        try {
            foreach ($package in (Get-ChildItem -LiteralPath $key -ErrorAction Stop |
                Where-Object { $_.PSChildName -match '^JernejSimoncic\.Wget(?:_|$)' })) {
                $location = (Get-ItemProperty -LiteralPath $package.PSPath -ErrorAction Stop).InstallLocation
                if ($location) {
                    Join-Path ([Environment]::ExpandEnvironmentVariables($location.Trim('"'))) 'wget.exe'
                }
            }
        }
        catch {}
    }
    # A portable package contains the real executable even if its alias is not yet usable.
    foreach ($root in ($roots | Select-Object -Unique)) {
        if (-not [IO.Directory]::Exists($root)) { continue }
        foreach ($package in (Get-ChildItem -LiteralPath $root -Directory -ErrorAction SilentlyContinue |
            Where-Object { $_.Name -match '^JernejSimoncic\.Wget(?:_|$)' })) {
            Join-Path $package.FullName 'wget.exe'
        }
    }
    foreach ($exe in @(Get-Command wget.exe -CommandType Application -All -ErrorAction SilentlyContinue)) {
        $exe.Source
    }
    # Read the persisted PATH, not just the snapshot inherited at CMD startup.
    foreach ($scope in @('User','Machine')) {
        try {
            $freshPath = [Environment]::GetEnvironmentVariable('Path', $scope)
            foreach ($entry in ($freshPath -split ';')) {
                if (-not $entry.Trim()) { continue }
                $directory = [Environment]::ExpandEnvironmentVariables($entry.Trim().Trim('"'))
                if ([IO.Path]::IsPathRooted($directory)) {
                    Join-Path $directory 'wget.exe'
                }
            }
        }
        catch {}
    }
}

function Find-MossWebBackend {
    $script:webProbeFailures = @()
    foreach ($candidate in @(Get-MossWebCandidates | Where-Object { $_ } | Select-Object -Unique)) {
        if (-not (Test-Path -LiteralPath $candidate -PathType Leaf -ErrorAction SilentlyContinue)) { continue }
        try {
            $ErrorActionPreference = 'Continue'
            $version = @(& $candidate '--no-config' '--version' 2>&1)
            $exitCode = $LASTEXITCODE
            $ErrorActionPreference = 'Stop'
            if ($exitCode -eq 0 -and @($version | Where-Object { ([string]$_).Trim() -match '^GNU Wget\s+1\.' }).Count) {
                return $candidate
            }
            $script:webProbeFailures += ($candidate + ' (version check exit ' + $exitCode + ')')
        }
        catch { $script:webProbeFailures += ($candidate + ' (could not launch)') }
    }
}

function Get-MossWebBackend([switch]$Install) {
    $backend = Find-MossWebBackend
    if ($backend) { return $backend }
    if (-not $Install) {
        foreach ($failure in $script:webProbeFailures) { Write-Result ('Rejected Wget: ' + $failure) }
        throw 'No usable GNU Wget found. Run web mirror to set it up automatically.'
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
    # WinGet may have updated PATH or created a portable package while CMD was open.
    for ($attempt = 0; $attempt -lt 5; $attempt++) {
        $backend = Find-MossWebBackend
        if ($backend) { break }
        if ($attempt -lt 4) { Start-Sleep -Milliseconds 300 }
    }
    if (-not $backend) {
        foreach ($failure in $script:webProbeFailures) { Write-Result ('Rejected Wget: ' + $failure) }
        throw ('GNU Wget setup did not produce a usable executable (WinGet exit ' + $code + '). Check the setup output; web doctor can retry discovery.')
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
