$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '../modules/EpsonWireless.ps1')

$script:profile = 'Previous'
$script:changes = @()
$script:answer = $false
$script:disconnects = 0

$wifi = [pscustomobject]@{}
$wifi | Add-Member ScriptMethod Interfaces {
    [pscustomobject]@{ Id = [Guid]::Empty; Description = 'Fixture'; State = 1 }
}
$wifi | Add-Member ScriptMethod Networks {
    [pscustomobject]@{ Ssid = 'Epson fixture'; Profile = 'Projector'; Signal = 80; Connectable = $true }
}
$wifi | Add-Member ScriptMethod CurrentProfile { $script:profile }
$wifi | Add-Member ScriptMethod Connect {
    param($id, $profile)
    $script:profile = $profile
    $script:changes += $profile
}
$wifi | Add-Member ScriptMethod Dispose {}

function Open-EpsonWifi { $wifi }
function Select-Moss($items, $prompt, [scriptblock]$Label) { $items[0] }
function Test-InteractiveMoss { $true }
function Confirm-Moss($prompt) { $script:answer }
function Test-ScanCancelled { $false }
function Write-Result($message) {}
function Disconnect-Epson([switch]$Quiet) { $script:disconnects++ }

Invoke-EpsonWifi 'join'
if ($script:changes.Count) { throw 'Wi-Fi changed before confirmation.' }
$script:answer = $true
Invoke-EpsonWifi 'join'
if ($script:profile -ne 'Projector' -or $script:epsonPreviousWifi.Profile -ne 'Previous') {
    throw 'The projector profile was not selected or the previous profile was lost.'
}
$script:answer = $false
Invoke-EpsonWifi 'restore'
if ($script:profile -ne 'Projector') { throw 'Wi-Fi restored before confirmation.' }
$script:answer = $true
Invoke-EpsonWifi 'restore'
if (($script:changes -join ',') -ne 'Projector,Previous' -or $script:epsonPreviousWifi -or $script:disconnects -ne 2) {
    throw 'Wi-Fi restore did not restore the previous profile and invalidate the Epson session.'
}
Write-Host 'Wi-Fi confirmation, prior profile, and restore fixture passed.'
