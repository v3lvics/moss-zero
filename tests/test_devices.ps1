$ErrorActionPreference = 'Stop'
$commands = [ordered]@{}
function Write-Result($message) {}
function Get-EpsonControls($session) { if ($session.Power) { 'on'; 'off' } }
function Connect-Epson($address) { $script:lastAddress = $address }
. (Join-Path $PSScriptRoot '../modules/Devices.ps1')

Save-MossDiscovery @(
    [pscustomobject]@{ Key = 'net:192.0.2.1'; Label = 'LAN'; Detail = 'Neighbor' }
    [pscustomobject]@{ Key = 'epson:192.0.2.1'; Label = 'Epson fixture'; Detail = 'PJLink'
        Device = @{ Identified = $true } }
    [pscustomobject]@{ Key = 'epson:192.0.2.2'; Label = 'PJLink responder'; Detail = 'Broadcast only' }
    [pscustomobject]@{ Key = 'usb:fixture'; Label = 'USB fixture'; Detail = 'USB' }
)
if ($script:mossDevices.Count -ne 3) { throw 'Expected three distinct devices.' }
$projectorResult = $script:mossDevices['ip:192.0.2.1']
if (($projectorResult.Sources -join '/') -ne 'LAN/PJLink') { throw 'Expected both sources for the projector.' }
if ((Get-MossDeviceState $projectorResult) -ne 'Identified') { throw 'Expected an identified device.' }
if ((Get-MossDeviceState $script:mossDevices['ip:192.0.2.2']) -ne 'Discovered') { throw 'An unverified responder should only be discovered.' }
Select-MossDevice '1'
Connect-MossDevice
if ($script:lastAddress -ne '192.0.2.1') { throw 'Connect ignored the selected result.' }
$script:projector = @{ IP = [IPAddress]'192.0.2.1'; Authenticated = $true; Power = $true }
if ((Get-MossDeviceState $projectorResult) -ne 'Connected session (authenticated), controllable') {
    throw 'Expected authenticated session and capability states.'
}
Select-MossDevice '3'
try { Connect-MossDevice; throw 'Unexpected USB control.' }
catch { if ($_.Exception.Message -notlike '*no confirmed control protocol*') { throw } }
Save-MossDiscovery @()
if ($script:mossDevices.Count -or $script:mossSelectedDevice) { throw 'An empty scan must clear stale selection.' }
Write-Host 'Device registry integration check passed.'
