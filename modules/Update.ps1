$script:mossRepository = 'https://github.com/v3lvics/moss-zero.git'
$script:mossChannel = 'main'
$script:mossHome = [IO.Path]::GetDirectoryName($env:MOSS_BOOTSTRAP)
$script:mossUpdateHome = Join-Path $script:mossHome '.moss-updates'
$script:mossVersion = [version]([IO.File]::ReadAllText((Join-Path (Split-Path $moduleFolder -Parent) 'VERSION')).Trim())

function Invoke-MossUpdateGit($git, $directory, $arguments, [int]$timeoutMs, [switch]$SignIn) {
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = $git
    $start.Arguments = '-c http.sslVerify=true -c http.followRedirects=false ' + $arguments
    $start.WorkingDirectory = $directory
    $start.UseShellExecute = $false
    $start.CreateNoWindow = -not $SignIn
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    foreach ($key in @($start.EnvironmentVariables.Keys)) {
        if ($key -match '^GIT_(DIR$|WORK_TREE$|COMMON_DIR$|OBJECT_DIRECTORY$|ALTERNATE_OBJECT_DIRECTORIES$|CONFIG|SSL_NO_VERIFY$|TRACE|CURL_VERBOSE$)') {
            $start.EnvironmentVariables.Remove($key)
        }
    }
    $start.EnvironmentVariables['GIT_TERMINAL_PROMPT'] = '0'
    $start.EnvironmentVariables['GCM_INTERACTIVE'] = if ($SignIn) { 'auto' } else { 'false' }
    $process = [Diagnostics.Process]::Start($start)
    try {
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($timeoutMs)) {
            throw 'The GitHub update check timed out.'
        }
        if ($process.ExitCode -ne 0) {
            $diagnostic = $stderr.GetAwaiter().GetResult()
            if ($diagnostic -match 'authentication|terminal prompts disabled|could not read Username|Repository not found|interaction.*disabled|logon failed') {
                throw 'GitHub access requires sign-in. Type update signin.'
            }
            throw 'GitHub update connection failed. Try update again later.'
        }
        $stdout.GetAwaiter().GetResult()
    }
    finally {
        if (-not $process.HasExited) { $process.Kill(); $null = $process.WaitForExit(1500) }
        $process.Dispose()
    }
}

function Read-MossReleaseVersion($text) {
    $value = ([string]$text).Trim()
    if ($value -notmatch '^(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})\.(0|[1-9][0-9]{0,4})$') {
        throw 'The GitHub update has an invalid VERSION file.'
    }
    [version]$value
}

function Install-MossUpdate($git, $scratch, $commit, [version]$version) {
    $installed = Join-Path $script:mossUpdateHome 'versions'
    $null = [IO.Directory]::CreateDirectory($installed)
    $pointer = Join-Path $script:mossUpdateHome 'active'
    $lock = [IO.File]::Open((Join-Path $script:mossUpdateHome 'install.lock'), 'OpenOrCreate', 'ReadWrite', 'None')
    try {
        if ([IO.File]::Exists($pointer)) {
            $active = [IO.File]::ReadAllText($pointer).Trim()
            if ($active -match '^[0-9a-f]{40}$') {
                $activeVersionFile = Join-Path (Join-Path $installed $active) 'VERSION'
                if ([IO.File]::Exists($activeVersionFile) -and
                    (Read-MossReleaseVersion ([IO.File]::ReadAllText($activeVersionFile))) -ge $version) {
                    Write-Result 'That version or a newer one is already installed. Restart Moss Zero.'
                    return
                }
            }
        }

        $destination = Join-Path $installed $commit
        if (-not [IO.Directory]::Exists($destination)) {
            $null = Invoke-MossUpdateGit $git $scratch "archive --format=zip --output=release.zip $commit" 12000
            Add-Type -AssemblyName System.IO.Compression.FileSystem
            $staged = Join-Path $scratch 'ready'
            $null = [IO.Directory]::CreateDirectory($staged)
            $archive = [IO.Compression.ZipFile]::OpenRead((Join-Path $scratch 'release.zip'))
            try {
                foreach ($entry in $archive.Entries) {
                    if ($entry.FullName -notmatch '^(?:MossZero\.cmd|VERSION|CHANGELOG\.md|modules/[a-zA-Z0-9_-]+\.(?:ps1|cs))$') { continue }
                    $path = Join-Path $staged $entry.FullName
                    $null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
                    [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $path)
                }
            }
            finally { $archive.Dispose() }

            foreach ($required in 'MossZero.cmd','VERSION','CHANGELOG.md','modules/Update.ps1','modules/Network.ps1',
                'modules/Bluetooth.ps1','modules/BluetoothWatch.cs','modules/Hardware.ps1','modules/Epson.ps1',
                'modules/Live.ps1','modules/LiveWorker.ps1','modules/Transport.ps1','modules/Devices.ps1','modules/Security.ps1',
                'modules/EpsonWifi.cs','modules/EpsonWireless.ps1','modules/EpsonDiagnose.ps1','modules/Web.ps1') {
                if (-not [IO.File]::Exists((Join-Path $staged $required))) { throw "Incomplete release: $required is missing." }
            }
            if ((Read-MossReleaseVersion ([IO.File]::ReadAllText((Join-Path $staged 'VERSION')))) -ne $version) {
                throw 'The staged release version did not match the update check.'
            }
            $program = [IO.File]::ReadAllText((Join-Path $staged 'MossZero.cmd'))
            $marker = '# MOSS POWERSHELL SOURCE'
            $offset = $program.LastIndexOf($marker)
            if ($offset -lt 0) { throw 'The staged launcher is invalid.' }
            $null = [ScriptBlock]::Create($program.Substring($offset))
            foreach ($module in [IO.Directory]::GetFiles((Join-Path $staged 'modules'), '*.ps1')) {
                $null = [ScriptBlock]::Create([IO.File]::ReadAllText($module))
            }
            [IO.Directory]::Move($staged, $destination)
        }
        $next = Join-Path $scratch 'active-next'
        [IO.File]::WriteAllText($next, $commit)
        if ([IO.File]::Exists($pointer)) { [IO.File]::Replace($next, $pointer, (Join-Path $scratch 'previous-active')) }
        else { [IO.File]::Move($next, $pointer) }
        Write-Result "Installed Moss Zero v$version. Restart Moss Zero to use it."
    }
    finally { $lock.Dispose() }
}

function Invoke-MossUpdate([switch]$SignIn, [version]$TargetVersion) {
    if ($TargetVersion -and $TargetVersion -le $script:mossVersion) {
        throw 'Choose a version newer than the running version.'
    }
    $git = (Get-Command git.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    if (-not $git) { Write-Result 'Git for Windows is needed for update checks.'; return }
    $scratch = Join-Path $script:mossUpdateHome ('check-' + [guid]::NewGuid().ToString('N'))
    try {
        $null = [IO.Directory]::CreateDirectory($scratch)
        $null = Invoke-MossUpdateGit $git $scratch 'init --bare --template= .' 3000
        $timeout = if ($SignIn) { 120000 } else { 4500 }
        if ($SignIn) { Write-Result 'Use the Git Credential Manager sign-in window if it opens.' }
        $depth = if ($TargetVersion) { 50 } else { 1 }
        $null = Invoke-MossUpdateGit $git $scratch "fetch --quiet --depth=$depth --no-tags $script:mossRepository refs/heads/$script:mossChannel" $timeout -SignIn:$SignIn
        $commit = (Invoke-MossUpdateGit $git $scratch 'rev-parse --verify FETCH_HEAD^{commit}' 3000).Trim()
        if ($commit -notmatch '^[0-9a-f]{40}$') { throw 'GitHub returned an invalid release commit.' }
        $version = Read-MossReleaseVersion (Invoke-MossUpdateGit $git $scratch "show ${commit}:VERSION" 3000)
        if ($TargetVersion -and $TargetVersion -ne $version) {
            $chosen = $null
            if ($TargetVersion -lt $version) {
                $history = Invoke-MossUpdateGit $git $scratch "log --first-parent --format=%H $commit -- VERSION" 3000
                foreach ($candidate in ($history.Trim() -split '\r?\n')) {
                    if ($candidate -notmatch '^[0-9a-f]{40}$') { continue }
                    $candidateVersion = Invoke-MossUpdateGit $git $scratch "show ${candidate}:VERSION" 3000
                    if ($candidateVersion.Trim() -eq $TargetVersion.ToString()) {
                        $chosen = $candidate
                        break
                    }
                }
            }
            if (-not $chosen) { throw "Version $TargetVersion was not found in the last $depth commits on $script:mossChannel." }
            $commit = $chosen
            $version = $TargetVersion
        }
        if ($version -le $script:mossVersion) {
            Write-Result "Moss Zero v$script:mossVersion is up to date."
            return
        }
        Write-Host '  UPDATE AVAILABLE' -ForegroundColor Cyan
        Write-Host "  v$script:mossVersion > v$version" -ForegroundColor Cyan
        if (-not (Test-InteractiveMoss)) { Write-Result 'Run update in an interactive CMD window to install.'; return }
        if (Confirm-Moss 'Install update?') {
            Install-MossUpdate $git $scratch $commit $version
        }
        else { Write-Result 'Update skipped.' }
    }
    catch {
        Write-Host ('  ' + (Get-MossDisplayText $_.Exception.Message)) -ForegroundColor DarkYellow
    }
    finally {
        $checkedRoot = [IO.Path]::GetFullPath($script:mossUpdateHome).TrimEnd('\') + '\'
        $checkedScratch = [IO.Path]::GetFullPath($scratch)
        if ($checkedScratch.StartsWith($checkedRoot, [StringComparison]::OrdinalIgnoreCase) -and
            [IO.Path]::GetFileName($checkedScratch) -match '^check-[0-9a-f]{32}$' -and [IO.Directory]::Exists($checkedScratch)) {
            try { [IO.Directory]::Delete($scratch, $true) } catch {}
        }
    }
}

$commands['version'] = @{ Usage = 'version'; Description = 'Show the installed version and GitHub channel'; Run = {
    Write-Result "Moss Zero v$script:mossVersion"
    Write-Host "  GitHub: v3lvics/moss-zero  |  Channel: $script:mossChannel" -ForegroundColor DarkGreen
} }
$commands['changelog'] = @{ Usage = 'changelog'; Description = 'Read the release history'; Run = {
    foreach ($line in [IO.File]::ReadLines((Join-Path (Split-Path $moduleFolder -Parent) 'CHANGELOG.md'))) {
        if ($line -match '^#') { Write-Host ($line -replace '^#+\s*','') -ForegroundColor Cyan }
        else { Write-Result $line }
    }
} }
$commands['update'] = @{ Usage = 'update [version|signin]'; Description = 'Check the latest release, choose a newer version, or sign in'; Run = {
    param($option)
    if (-not $option) { Invoke-MossUpdate }
    elseif ($option -eq 'signin') {
        if (-not (Test-InteractiveMoss)) { throw 'Sign-in requires interactive CMD.' }
        Invoke-MossUpdate -SignIn
    }
    elseif ($option -match '^v?([0-9]+\.[0-9]+\.[0-9]+)$') {
        Invoke-MossUpdate -TargetVersion (Read-MossReleaseVersion $Matches[1])
    }
    else { throw 'Usage: update [version|signin].' }
} }
