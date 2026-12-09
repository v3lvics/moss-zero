param($source, $subnet, $moduleFolder, $state)

$ErrorActionPreference = 'Stop'
$commands = [ordered]@{}
foreach ($file in 'Network.ps1', 'Bluetooth.ps1', 'Transport.ps1', 'Epson.ps1') {
    . ([ScriptBlock]::Create([IO.File]::ReadAllText((Join-Path $moduleFolder $file))))
}

function Test-ScanCancelled { $state.Stop }
function Set-LiveStatus($message) { $state["status-$source"] = "${source}: $message" }
function Publish-LiveItems($items) { $state["items-$source"] = @($items | ForEach-Object { $_ }) }

function Read-LiveWiFi {
    $text = Invoke-MossNative 'netsh.exe' 'wlan show networks mode=bssid' -Capture
    $matches = [regex]::Matches($text, '(?ims)^\s*SSID\s+\d+[ \t]*:[ \t]*([^\r\n]*)(?:\r?\n).*?(?=^\s*(?:SSID\s+\d+\s*:|Interface name\s*:)|\z)')
    if (-not $matches.Count -and $text -match '(?i)denied|permission|not found|not running|no wireless interface') {
        Set-LiveStatus (($text -split '[\r\n]+' | Where-Object { $_.Trim() } | Select-Object -Last 1).Trim())
        return
    }
    Publish-LiveItems @(foreach ($match in $matches) {
        $name = $match.Groups[1].Value.Trim()
        $bssids = @([regex]::Matches($match.Value, '(?im)^\s*BSSID\s+\d+\s*:\s*([0-9a-f:-]+)') |
            ForEach-Object { $_.Groups[1].Value })
        $key = if ($bssids.Count) { $bssids[0] } else { $match.Index }
        [pscustomobject]@{
            Key = "wifi:$name/${key}"; Label = "Wi-Fi  $(if ($name) { $name } else { '(hidden SSID)' })"
            Detail = @($match.Value.Trim() -split '\r?\n' | ForEach-Object { $_.Trim() } |
                Where-Object { $_ -notmatch '^(Network type|Encryption)\s*:' } | Select-Object -First 5)
        }
    })
    Set-LiveStatus 'refreshing Windows results'
}

function Run-LiveBluetooth {
    $adapter = Get-MossBluetoothAdapter
    if (-not $adapter) { throw 'No Bluetooth adapter found.' }
    Initialize-BluetoothWatcher
    $selectors = [ordered]@{}
    if ($adapter.IsClassicSupported) { $selectors['Classic'] = '{e0cbf06c-cd8b-4647-bb8a-263b43f0f974}' }
    if ($adapter.IsLowEnergySupported) { $selectors['BLE'] = '{bb7bb05e-5972-42b5-94fc-76eaa7084d49}' }
    if (-not $selectors.Count) { throw 'No supported Bluetooth transports.' }
    [string[]]$properties = 'System.ItemNameDisplay', 'System.Devices.Aep.DeviceAddress', 'System.Devices.Aep.IsConnected',
        'System.Devices.Aep.IsPaired', 'System.Devices.Aep.IsPresent', 'System.Devices.Aep.SignalStrength'
    $watchers = @()
    try {
        foreach ($transport in $selectors.Keys) {
            $query = 'System.Devices.Aep.ProtocolId:="{0}"' -f $selectors[$transport]
            $watcher = [MossZero.BluetoothWatch]::new($query, $transport, $properties)
            $watchers += $watcher
            $watcher.Start()
        }
        Set-LiveStatus 'listening'
        while (-not $state.Stop) {
            Publish-LiveItems @(foreach ($watcher in $watchers) {
                foreach ($device in $watcher.Snapshot()) {
                    if (-not ($device.Present -or $device.Connected -or ($null -eq $device.Present -and $device.Signal -lt 0))) { continue }
                    [pscustomobject]@{
                        Key = "bt:$($device.Id)"; Label = "BT  $(Get-BluetoothCaption $device)"; Device = $device
                        Detail = @("Bluetooth $($device.Transport)   $($device.Name)", "Address: $($device.Address)",
                            "Paired: $($device.Paired)   Connected: $($device.Connected)", "Signal: $($device.Signal)")
                    }
                }
            })
            if (@($watchers | Where-Object { $_.Status -eq 'Aborted' }).Count) {
                Set-LiveStatus 'Windows stopped a discovery provider; retrying'
                return
            }
            Start-Sleep -Milliseconds 250
        }
    }
    finally { foreach ($watcher in $watchers) { $watcher.Dispose() } }
}

function Read-LiveUsb {
    $devices = Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -like 'USB\*' }
    Publish-LiveItems @(foreach ($device in $devices) {
        $name = if ($device.FriendlyName) { $device.FriendlyName } else { $device.InstanceId }
        [pscustomobject]@{ Key = "usb:$($device.InstanceId)"; Label = "USB  $name"
            Detail = @($name, "Class: $($device.Class)", "Status: $($device.Status)", "ID: $($device.InstanceId)") }
    })
    Set-LiveStatus 'monitoring'
}

function Add-LiveNetworkDevice($results, $address, $seen, $mac) {
    $results[$address] = [pscustomobject]@{ Key = "net:$address"; Label = "LAN  $address"
        Detail = @("IPv4: $address", "Seen by: $seen", "MAC: $mac") }
    Publish-LiveItems $results.Values
}

function Sync-LiveNeighbors($results) {
    $lines = & (Join-Path ([Environment]::SystemDirectory) 'arp.exe') -a -N $subnet.LocalAddress.ToString()
    foreach ($line in $lines) {
        if ($line -notmatch '^\s*(\d+\.\d+\.\d+\.\d+)\s+((?:[0-9a-f]{2}-){5}[0-9a-f]{2})\s+') { continue }
        $address = $Matches[1]
        $mac = $Matches[2]
        $number = ConvertTo-IPv4Number ([IPAddress]::Parse($address))
        if ($number -ge $subnet.First -and $number -le $subnet.Last -and
            ([Convert]::ToInt32($mac.Substring(0, 2), 16) -band 1) -eq 0 -and -not $results.Contains($address)) {
            Add-LiveNetworkDevice $results $address 'Windows ARP cache' $mac
        }
    }
}

function Read-LiveNetwork {
    $results = [ordered]@{}
    Sync-LiveNeighbors $results
    if ($subnet.Last - $subnet.First -ge 1022) {
        Publish-LiveItems $results.Values
        Set-LiveStatus 'watching local ARP cache'
        return
    }
    Set-LiveStatus "checking $($subnet.Adapter)"
    for ($first = $subnet.First; -not $state.Stop -and $first -le $subnet.Last; $first += 24) {
        $batch = @(for ($n = $first; $n -le [Math]::Min($first + 23, $subnet.Last); $n++) {
            $ip = ConvertFrom-IPv4Number $n
            if ($ip.Equals($subnet.LocalAddress)) { continue }
            $ping = New-Object Net.NetworkInformation.Ping
            try { [pscustomobject]@{ Client = $ping; Task = $ping.SendPingAsync($ip, 450) } }
            catch { $ping.Dispose() }
        })
        try {
            foreach ($probe in $batch) {
                if ($state.Stop) { break }
                try { $reply = $probe.Task.GetAwaiter().GetResult() } catch { continue }
                if ($reply.Status -eq 'Success') {
                    Add-LiveNetworkDevice $results $reply.Address.ToString() "ICMP ($($reply.RoundtripTime) ms)" ''
                }
            }
        }
        finally { foreach ($probe in $batch) { $probe.Client.Dispose() } }
    }
    Sync-LiveNeighbors $results
    Publish-LiveItems $results.Values
}

function Read-PjCandidate($results, $address, $mac, $client) {
    try {
        $greeting = Read-MossCrFrame $client 'PJLink'
        if ($greeting -notmatch '^PJLINK (0|1 [0-9a-f]{8}|2 [0-9a-f]{32})$') { return }
        $model = 'PJLink password required; Epson model unverified'
        if ($greeting -eq 'PJLINK 0') {
            $client.Dispose()
            $session = @{ IP = $address; Password = $null; LocalAddress = $subnet.LocalAddress }
            $identity = Invoke-PjLink $session '%1INF1 ?', '%1INF2 ?' -Optional
            if ($identity['%1INF1'] -notmatch '\bEPSON\b') { return }
            $model = "Epson $($identity['%1INF2'])"
        }
        $ip = $address.ToString()
        $device = [pscustomobject]@{ IP = $ip; MAC = $mac; Model = $model; Identified = ($greeting -eq 'PJLINK 0') }
        $results[$ip] = [pscustomobject]@{ Key = "epson:$ip"; Label = "$ip  $model"; Device = $device
            Detail = @($model, "IPv4: $ip", "MAC: $mac", 'Use epson connect <ip> to authenticate or control.') }
        Publish-LiveItems $results.Values
    }
    catch {
        if ($mac -and -not $results.Contains($address.ToString())) {
            $ip = $address.ToString()
            $model = 'PJLink broadcast responder; Epson model unverified'
            $device = [pscustomobject]@{ IP = $ip; MAC = $mac; Model = $model }
            $results[$ip] = [pscustomobject]@{ Key = "epson:$ip"; Label = "$ip  $model"; Device = $device
                Detail = @($model, "IPv4: $ip", "MAC: $mac") }
            Publish-LiveItems $results.Values
        }
    }
}

function Receive-LiveProjectors($udp, $results) {
    if (-not $udp) { return }
    for ($i = 0; -not $state.Stop -and $udp.Available -gt 0 -and $i -lt 24; $i++) {
        $peer = [Net.IPEndPoint]::new([IPAddress]::Any, 0)
        $packet = $udp.Receive([ref]$peer)
        if ([Text.Encoding]::ASCII.GetString($packet) -notmatch '^%2ACKN=((?:[0-9a-f]{2}:){5}[0-9a-f]{2})\r$') { continue }
        $mac = $Matches[1]
        $number = ConvertTo-IPv4Number $peer.Address
        if ($number -lt $subnet.First -or $number -gt $subnet.Last) { continue }
        $client = [Net.Sockets.TcpClient]::new()
        try {
            $client.Client.Bind([Net.IPEndPoint]::new($subnet.LocalAddress, 0))
            $connection = $client.ConnectAsync($peer.Address, 4352)
            if (-not $connection.Wait(600)) { throw 'PJLink unavailable.' }
            Read-PjCandidate $results $peer.Address $mac $client
        }
        catch {
            $ip = $peer.Address.ToString()
            if ($results.Contains($ip)) { continue }
            $model = 'PJLink broadcast responder; Epson model unverified'
            $device = [pscustomobject]@{ IP = $ip; MAC = $mac; Model = $model }
            $results[$ip] = [pscustomobject]@{ Key = "epson:$ip"; Label = "$ip  $model"; Device = $device; Detail = @($model, "MAC: $mac") }
            Publish-LiveItems $results.Values
        }
        finally { $client.Dispose() }
    }
}

function Read-LiveProjectors {
    $results = [ordered]@{}
    $udp = $null
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $canProbe = ($subnet.Last - $subnet.First) -lt 1022
    try {
        try {
            $udp = [Net.Sockets.UdpClient]::new([Net.IPEndPoint]::new([IPAddress]::Any, 4352))
            $udp.EnableBroadcast = $true
            $target = [Net.IPEndPoint]::new($subnet.Broadcast, 4352)
            $data = [Text.Encoding]::ASCII.GetBytes("%2SRCH`r")
            $null = $udp.Send($data, $data.Length, $target)
        }
        catch {
            if ($udp) { $udp.Dispose(); $udp = $null }
            if (-not $canProbe) { throw }
        }
        if ($canProbe) {
            $method = if ($udp) { 'broadcast + direct PJLink' } else { 'direct PJLink (broadcast unavailable)' }
            Set-LiveStatus $method
            for ($first = $subnet.First; -not $state.Stop -and $first -le $subnet.Last; $first += 24) {
                Receive-LiveProjectors $udp $results
                $batch = @(for ($n = $first; $n -le [Math]::Min($first + 23, $subnet.Last); $n++) {
                    $ip = ConvertFrom-IPv4Number $n
                    if ($ip.Equals($subnet.LocalAddress) -or $results.Contains($ip.ToString())) { continue }
                    $client = [Net.Sockets.TcpClient]::new()
                    try {
                        $client.Client.Bind([Net.IPEndPoint]::new($subnet.LocalAddress, 0))
                        [pscustomobject]@{ IP = $ip; Client = $client; Task = $client.ConnectAsync($ip, 4352) }
                    }
                    catch { $client.Dispose() }
                })
                try {
                    $deadline = [Diagnostics.Stopwatch]::StartNew()
                    while (-not $state.Stop -and $deadline.ElapsedMilliseconds -lt 600 -and
                        @($batch | Where-Object { -not $_.Task.IsCompleted }).Count) {
                        Start-Sleep -Milliseconds 50
                    }
                    foreach ($probe in $batch) {
                        if ($state.Stop) { break }
                        if ($probe.Task.Status -eq 'RanToCompletion' -and $probe.Client.Connected) {
                            Read-PjCandidate $results $probe.IP '' $probe.Client
                        }
                    }
                }
                finally { foreach ($probe in $batch) { $probe.Client.Dispose() } }
            }
        }
        else { Set-LiveStatus 'broadcast only on this subnet' }
        while ($udp -and -not $state.Stop -and $clock.Elapsed.TotalSeconds -lt 30) {
            Receive-LiveProjectors $udp $results
            Start-Sleep -Milliseconds 125
        }
        Publish-LiveItems $results.Values
    }
    finally { if ($udp) { $udp.Dispose() } }
}

Set-LiveStatus 'starting'
while (-not $state.Stop) {
    try {
        switch ($source) {
            'Wi-Fi' { Read-LiveWiFi }
            'Bluetooth' { Run-LiveBluetooth }
            'USB' { Read-LiveUsb }
            'Network' { Read-LiveNetwork }
            'Epson' { Read-LiveProjectors }
        }
    }
    catch { Set-LiveStatus $_.Exception.Message }
    $delay = if ($source -in 'Network', 'Epson') { 12 } else { 4 }
    for ($tick = 0; $tick -lt $delay * 4 -and -not $state.Stop; $tick++) { Start-Sleep -Milliseconds 250 }
}
