@echo off
setlocal
set "MOSS_BOOTSTRAP=%~f0"
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -Mta -Command "$env:MOSS_PROGRAM = $env:MOSS_BOOTSTRAP; $root = [IO.Path]::GetDirectoryName($env:MOSS_BOOTSTRAP); $updates = Join-Path $root '.moss-updates'; $pointer = Join-Path $updates 'active'; try { if ([IO.File]::Exists($pointer)) { $commit = [IO.File]::ReadAllText($pointer).Trim(); if ($commit -match '^[0-9a-f]{40}$') { $candidate = Join-Path (Join-Path $updates ('versions/' + $commit)) 'MossZero.cmd'; if ([IO.File]::Exists($candidate)) { $env:MOSS_PROGRAM = $candidate } } } } catch {}; $source = [IO.File]::ReadAllText($env:MOSS_PROGRAM); $marker = '# MOSS POWERSHELL SOURCE'; . ([ScriptBlock]::Create($source.Substring($source.LastIndexOf($marker))))"
set "moss_status=%errorlevel%"
if not "%moss_status%"=="0" pause
exit /b %moss_status%
# MOSS POWERSHELL SOURCE
# Add a command by registering its name, usage, description, and action here.
$commands = [ordered]@{
    help = @{
        Usage = 'help'
        Description = 'Show available commands'
        Run = {
            $categories = [ordered]@{
                Console = 'help','status','time','echo','privacy','clear','exit'
                'Release and updates' = 'version','changelog','update'
                'Wireless and network' = 'wifi','bt','net'
                'Device discovery and control' = 'discover','devices','select','inspect','connect','remote','disconnect'
                'Projector' = 'epson','monitor'
                Web = 'web'
                Security = 'sec'
                'Hardware and discovery' = 'hardware','usb','sys','scan'
            }
            foreach ($category in $categories.GetEnumerator()) {
                Write-Section $category.Key
                foreach ($name in $category.Value) {
                    $command = $commands[$name]
                    Write-Result ('  {0,-18} {1}' -f $command.Usage, $command.Description)
                }
            }
        }
    }
    status = @{
        Usage = 'status'
        Description = 'Show the computer name, Windows version, and folder'
        Run = {
            Write-Result "Computer  $env:COMPUTERNAME"
            Write-Result "Windows   $([Environment]::OSVersion.Version)"
            Write-Result "Folder    $((Get-Location).Path)"
        }
    }
    time = @{
        Usage = 'time'
        Description = 'Show the local date and time'
        Run = { Write-Host (Get-Date -Format 'yyyy-MM-dd HH:mm:ss zzz') }
    }
    echo = @{
        Usage = 'echo <text>'
        Description = 'Print text as entered'
        Run = { param($argument) Write-Host $argument }
    }
    privacy = @{
        Usage = 'privacy [on|off]'
        Description = 'Show or change screen masking of this PC''s identifying details'
        Run = {
            param($setting)
            if ($setting -eq 'on') { $script:privacyEnabled = $true; Initialize-MossPrivacy }
            elseif ($setting -eq 'off') { $script:privacyEnabled = $false }
            elseif ($setting) { throw 'Usage: privacy [on|off]' }
            if ($script:privacyEnabled) { Write-Result 'Screen privacy is on.' }
            else { Write-Result 'Screen privacy is off.' }
        }
    }
    clear = @{
        Usage = 'clear'
        Description = 'Clear the screen'
        Run = { Clear-Host }
    }
    exit = @{
        Usage = 'exit'
        Description = 'Close Moss Zero'
        Run = { $script:running = $false }
    }
}

function Write-Section($title) {
    Write-Host (Get-MossDisplayText "`n  $title") -ForegroundColor DarkGreen
}
$script:privacyEnabled = $true
function Initialize-MossPrivacy {
    $names = @($env:COMPUTERNAME, $env:USERNAME) | Where-Object { $_ -and $_.Length -gt 1 }
    $addresses = @()
    try {
        foreach ($adapter in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
            if ($adapter.NetworkInterfaceType -eq 'Loopback') { continue }
            $mac = $adapter.GetPhysicalAddress().ToString()
            if ($mac -match '^[0-9A-Fa-f]{12}$') {
                $addresses += $mac
                $pairs = [regex]::Matches($mac, '..') | ForEach-Object Value
                $addresses += ($pairs -join '-'), ($pairs -join ':')
            }
            foreach ($ip in $adapter.GetIPProperties().UnicastAddresses) {
                $addresses += $ip.Address.ToString()
            }
        }
    }
    catch {}
    $privateValues = @($names) + @($addresses)
    $escaped = @($privateValues | Where-Object { $_ } | Sort-Object -Unique | Sort-Object -Property Length -Descending |
        ForEach-Object { [regex]::Escape($_) })
    $script:privacyPattern = if ($escaped.Count) { '(?i)(?<![a-z0-9])(?:' + ($escaped -join '|') + ')(?![a-z0-9])' }
}
function Get-MossDisplayText($message) {
    $text = [string]$message -replace '[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]', ' '
    if ($script:privacyEnabled -and $script:privacyPattern) { return ($text -replace $script:privacyPattern, '[private]') }
    $text
}
function Write-Result($message) {
    Write-Host (Get-MossDisplayText $message) -ForegroundColor Green
}
function Show-Table($rows) {
    if (@($rows).Count) {
        Write-Result (($rows | Format-Table -AutoSize -Wrap | Out-String -Width 140).TrimEnd())
    }
    else { Write-Result 'No results.' }
}
function Read-Moss($prompt) {
    Write-Host $prompt -ForegroundColor Green -NoNewline
    [Console]::ReadLine()
}
function Confirm-Moss($prompt) {
    (Read-Moss "$prompt [y/N] ") -match '^y(es)?$'
}
function Test-InteractiveMoss {
    -not ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected)
}
function Select-Moss($items, $prompt, [scriptblock]$Label) {
    if (-not $items.Count) { return }
    if ((Test-InteractiveMoss) -and $Label) {
        Write-Section $prompt
        Write-Host '  Up/Down moves, Enter selects, Esc goes back.' -ForegroundColor Cyan
        $selectedIndex = 0
        $pageSize = [Math]::Min(8, [Math]::Max(1, [Console]::WindowHeight - 5))
        $rows = [Math]::Min($pageSize, $items.Count)
        $top = [Console]::CursorTop
        for ($i = 0; $i -le $rows; $i++) { Write-Host '' }
        $top = [Console]::CursorTop - $rows - 1
        try {
            while ($true) {
                $page = $selectedIndex - ($selectedIndex % $pageSize)
                [Console]::SetCursorPosition(0, $top)
                $width = [Math]::Max(1, [Math]::Min([Console]::WindowWidth, [Console]::BufferWidth) - 1)
                for ($i = 0; $i -lt $rows; $i++) {
                    $index = $page + $i
                    $color = 'DarkGreen'
                    $line = ''
                    if ($index -lt $items.Count) {
                        $cursor = ' '
                        if ($index -eq $selectedIndex) { $cursor = '>'; $color = 'Cyan' }
                        $caption = (Get-MossDisplayText (& $Label $items[$index])) -replace '[\x00-\x1f\x7f]', ' '
                        $line = ' {0} {1,3}  {2}' -f $cursor, ($index + 1), $caption
                    }
                    Write-Host $line.Substring(0, [Math]::Min($width, $line.Length)).PadRight($width) -ForegroundColor $color
                }
                $pageLabel = '     {0} of {1}' -f ($selectedIndex + 1), $items.Count
                Write-Host $pageLabel.Substring(0, [Math]::Min($width, $pageLabel.Length)).PadRight($width) -ForegroundColor DarkGray
                switch ([Console]::ReadKey($true).Key) {
                    'UpArrow' { $selectedIndex = ($selectedIndex + $items.Count - 1) % $items.Count }
                    'DownArrow' { $selectedIndex = ($selectedIndex + 1) % $items.Count }
                    'PageUp' { $selectedIndex = [Math]::Max(0, $selectedIndex - $pageSize) }
                    'PageDown' { $selectedIndex = [Math]::Min($items.Count - 1, $selectedIndex + $pageSize) }
                    'Home' { $selectedIndex = 0 }
                    'End' { $selectedIndex = $items.Count - 1 }
                    'Enter' { return $items[$selectedIndex] }
                    'Escape' { return }
                }
            }
        }
        catch [System.IO.IOException] {}
        catch [ArgumentOutOfRangeException] {}
    }
    $reply = Read-Moss "$prompt (0 cancels): "
    if ([string]::IsNullOrWhiteSpace($reply) -or $reply -eq '0') { return }
    $number = 0
    if (-not [int]::TryParse($reply, [ref]$number) -or $number -lt 1 -or $number -gt $items.Count) {
        throw 'Choose a number from the list.'
    }
    $items[$number - 1]
}
function Write-ScanProgress($label, [double]$fraction) {
    if (-not (Test-InteractiveMoss)) { return }
    $fraction = [Math]::Max(0.0, [Math]::Min(1.0, $fraction))
    $filled = [int][Math]::Floor(18 * $fraction)
    $line = '  [{0}{1}] {2,3}%  {3}' -f ('#' * $filled), ('-' * (18 - $filled)),
        ([int](100 * $fraction)), $label
    $width = [Math]::Max(1, [Math]::Min([Console]::WindowWidth, [Console]::BufferWidth) - 1)
    Write-Host ("`r" + $line.Substring(0, [Math]::Min($width, $line.Length)).PadRight($width)) -NoNewline -ForegroundColor Cyan
}
function Complete-ScanProgress {
    if (Test-InteractiveMoss) { Write-Host '' }
}
function Test-ScanCancelled {
    if ([Console]::IsInputRedirected) { return $false }
    try {
        while ([Console]::KeyAvailable) {
            if ([Console]::ReadKey($true).Key -eq 'Escape') {
                $script:scanCancelled = $true
                return $true
            }
        }
    }
    catch [InvalidOperationException] {}
    return $false
}
function Write-Scan($message) {
    Write-Result "$message Press Esc to cancel."
}
function Show-ModuleHelp($module) {
    foreach ($entry in $module.GetEnumerator()) {
        Write-Result ('  {0,-31} {1}' -f $entry.Value.Usage, $entry.Value.Description)
    }
}
function Invoke-Module($module, $line) {
    if ([string]::IsNullOrWhiteSpace($line) -or $line.Trim() -eq 'help') {
        Show-ModuleHelp $module
        return
    }
    $parts = $line.Trim() -split '\s+', 2
    $verb = $parts[0].ToLowerInvariant()
    if (-not $module.Contains($verb)) { throw "Unknown command: $verb. See module help." }
    & $module[$verb].Run $parts[1]
}

$ErrorActionPreference = 'Stop'
$moduleFolder = Join-Path ([IO.Path]::GetDirectoryName($env:MOSS_PROGRAM)) 'modules'
foreach ($file in 'Network.ps1', 'Bluetooth.ps1', 'Hardware.ps1', 'Transport.ps1', 'Epson.ps1', 'EpsonWireless.ps1', 'EpsonDiagnose.ps1', 'Live.ps1', 'Devices.ps1', 'Security.ps1', 'Web.ps1', 'Update.ps1') {
    . ([ScriptBlock]::Create([IO.File]::ReadAllText((Join-Path $moduleFolder $file))))
}

Initialize-MossPrivacy
Write-Host ''
Write-Host '  +-----------------------------------------+' -ForegroundColor DarkGreen
Write-Host '  |   M O S S   Z E R O                     |' -ForegroundColor Green
Write-Host ('  |   Windows multitool  |  v{0,-16}|' -f $script:mossVersion) -ForegroundColor Cyan
Write-Host '  +-----------------------------------------+' -ForegroundColor DarkGreen
Write-Host '  help  /  scan all  /  changelog' -ForegroundColor Green
Write-Host ''

$script:running = $true
while ($script:running) {
    Write-Host 'mosszero> ' -ForegroundColor Green -NoNewline
    $line = [Console]::ReadLine()
    if ($null -eq $line) { break }
    if ($line -notmatch '^\s*(\S+)(?:\s+(.*))?$') { continue }

    $name = $Matches[1].ToLowerInvariant()
    $argument = $Matches[2]
    if (-not $commands.Contains($name)) {
        Write-Host "Unknown command: $name. Type help." -ForegroundColor Yellow
        continue
    }

    try {
        $script:scanCancelled = $false
        & $commands[$name].Run $argument
    }
    catch {
        Write-Host (Get-MossDisplayText $_.Exception.Message) -ForegroundColor Yellow
    }
}
Disconnect-Epson -Quiet
