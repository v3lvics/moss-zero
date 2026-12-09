$script:mossDevices = [ordered]@{}
$script:mossSelectedDevice = $null

function Save-MossDiscovery($rows) {
    $devices = [ordered]@{}
    foreach ($row in $rows) {
        $key = $row.Key
        $kind = ($key -split ':', 2)[0]
        $address = $null
        if ($kind -in 'net', 'epson') {
            $address = ($key -split ':', 2)[1]
            $key = "ip:$address"
        }
        if (-not $devices.Contains($key)) {
            $devices[$key] = [pscustomobject]@{
                Key = $key; Address = $address; Label = $row.Label; Epson = $false
                Identified = $false; Sources = @(); Details = @()
            }
        }
        $device = $devices[$key]
        $source = @{ net = 'LAN'; epson = 'PJLink'; bt = 'Bluetooth'; wifi = 'Wi-Fi'; usb = 'USB' }[$kind]
        if ($source -notin $device.Sources) { $device.Sources += $source }
        $device.Details += $row.Detail
        if ($kind -eq 'epson') {
            $device.Epson = $true
            $device.Identified = [bool]$row.Device.Identified
            $device.Label = $row.Label
        }
    }
    $script:mossDevices = $devices
    if ($script:mossSelectedDevice -and -not $devices.Contains($script:mossSelectedDevice)) {
        $script:mossSelectedDevice = $null
    }
}

function Get-MossDeviceState($device) {
    if ($script:projector -and $device.Address -eq $script:projector.IP.ToString()) {
        $auth = if ($script:projector.Authenticated) { 'authenticated' }
            elseif ($script:projector.WebOnly) { 'no Web API password requested' }
            else { 'no PJLink password required' }
        $state = "Connected session ($auth)"
        if (@(Get-EpsonControls $script:projector).Count) { $state += ', controllable' }
        return $state
    }
    if ($device.Identified) { return 'Identified' }
    'Discovered'
}

function Show-MossDevices {
    $number = 0
    Show-Table @(foreach ($device in $script:mossDevices.Values) {
        $number++
        [pscustomobject]@{
            Number = $number; Device = $device.Label; Sources = $device.Sources -join ', '
            State = Get-MossDeviceState $device
        }
    })
    if ($script:projector) { Write-Result "Active Epson session: $($script:projector.IP)" }
}

function Select-MossDevice($argument) {
    $entries = @($script:mossDevices.Values)
    if (-not $entries.Count) { throw 'No discovery results. Run discover or connect epson <ip>.' }
    if ($argument) {
        $number = 0
        if (-not [int]::TryParse($argument.Trim(), [ref]$number) -or $number -lt 1 -or $number -gt $entries.Count) {
            throw 'Choose a number from devices.'
        }
        $device = $entries[$number - 1]
    }
    else {
        $device = Select-Moss $entries 'Select a discovered device' { param($entry) $entry.Label }
        if (-not $device) { return }
    }
    $script:mossSelectedDevice = $device.Key
    Write-Result "Selected: $($device.Label)"
}

function Show-MossDevice {
    if (-not $script:mossSelectedDevice) {
        if ($script:projector) { Show-EpsonInfo; return }
        throw 'Use devices and select to choose a result.'
    }
    $device = $script:mossDevices[$script:mossSelectedDevice]
    Write-Section $device.Label
    Write-Result "State: $(Get-MossDeviceState $device)"
    Write-Result "Sources: $($device.Sources -join ', ')"
    foreach ($line in ($device.Details | Select-Object -Unique)) { Write-Result $line }
}

function Connect-MossDevice($argument) {
    if ($argument -match '^epson\s+\S') {
        Connect-Epson ($argument -split '\s+', 2)[1]
        $key = "ip:$($script:projector.IP)"
        $script:mossSelectedDevice = if ($script:mossDevices.Contains($key)) { $key }
        return
    }
    if ($argument) { throw 'Usage: connect [epson <ip> [[web] http|https[:port]]]' }
    if (-not $script:mossSelectedDevice) { throw 'Select a PJLink result or use connect epson <ip>.' }
    $device = $script:mossDevices[$script:mossSelectedDevice]
    if (-not $device.Epson) { throw 'This result has no confirmed control protocol. For an Epson, use connect epson <ip>.' }
    Connect-Epson $device.Address
}

function Show-MossRemote {
    $session = Get-EpsonSession
    if ($script:mossSelectedDevice -and $script:mossDevices[$script:mossSelectedDevice].Address -ne $session.IP.ToString()) {
        throw 'The selected result differs from the active projector. Use connect to verify the selected device first.'
    }
    Show-EpsonRemote
}

function Start-MossDiscovery {
    if (-not (Test-InteractiveMoss)) { throw 'Run discover in an interactive CMD window. For manual entry, use connect epson <ip>.' }
    $network = Select-LiveSubnet 'Select an authorized local network (Esc scans hardware only)' -AllowMissing
    $sources = @('Wi-Fi', 'Bluetooth', 'USB')
    if ($network) { $sources += 'Network', 'Epson' }
    Show-LiveDiscovery $sources $network -SaveDevices
    Write-Result 'Use devices to list results or connect epson <ip> for manual entry.'
}

$commands['discover'] = @{ Usage = 'discover'; Description = 'Discover hardware and devices on a selected local network'; Run = { Start-MossDiscovery } }
$commands['devices'] = @{ Usage = 'devices'; Description = 'List devices from the last combined discovery'; Run = { Show-MossDevices } }
$commands['select'] = @{ Usage = 'select [number]'; Description = 'Select a device from discovery'; Run = { param($value) Select-MossDevice $value } }
$commands['inspect'] = @{ Usage = 'inspect'; Description = 'Show evidence and state for the selected device'; Run = { Show-MossDevice } }
$commands['connect'] = @{ Usage = 'connect [epson <ip>]'; Description = 'Open an Epson session using a selected result or IP'; Run = { param($value) Connect-MossDevice $value } }
$commands['remote'] = @{ Usage = 'remote'; Description = 'Show the controls for the active Epson session'; Run = { Show-MossRemote } }
$commands['disconnect'] = @{ Usage = 'disconnect'; Description = 'Clear the active Epson session and its credentials'; Run = { Disconnect-Epson } }
$commands['monitor'] = @{ Usage = 'monitor [on|off]'; Description = 'Show PJLink and Epson Web API activity with payloads omitted'; Run = {
    param($value)
    switch ($value) {
        'on' { $script:mossProtocolMonitor = $true }
        'off' { $script:mossProtocolMonitor = $false }
        { $_ -and $_ -notin 'on', 'off' } { throw 'Usage: monitor [on|off]' }
    }
    $status = if ($script:mossProtocolMonitor) { 'on' } else { 'off' }
    Write-Result "Protocol monitor is $status."
} }
