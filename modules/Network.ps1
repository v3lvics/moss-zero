function Invoke-MossNative($program, $arguments, [switch]$Cancelable, [switch]$Capture) {
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = Join-Path ([Environment]::SystemDirectory) $program
    $start.Arguments = $arguments
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.StandardOutputEncoding = [Console]::OutputEncoding
    $start.StandardErrorEncoding = [Console]::OutputEncoding
    $child = [Diagnostics.Process]::Start($start)
    try {
        $stdout = $child.StandardOutput.ReadToEndAsync()
        $stderr = $child.StandardError.ReadToEndAsync()
        $clock = [Diagnostics.Stopwatch]::StartNew()
        while (-not $child.WaitForExit(100)) {
            if ($clock.Elapsed.TotalSeconds -ge 20) { throw "$program timed out." }
            if ($Cancelable -and (Test-ScanCancelled)) {
                Write-Result 'Scan cancelled.'
                return
            }
        }
        $output = ($stdout.GetAwaiter().GetResult() + $stderr.GetAwaiter().GetResult()).TrimEnd()
        if ($Capture) { return $output }
        if ($output) { Write-Result $output }
    }
    finally {
        if (-not $child.HasExited) { $child.Kill() }
        $child.Dispose()
    }
}

function Show-WifiScan([switch]$Overview) {
    if ((Test-InteractiveMoss) -and -not $Overview) {
        Show-LiveDiscovery 'Wi-Fi'
        return
    }
    Write-Scan 'Reading nearby Wi-Fi networks from Windows.'
    Invoke-MossNative 'netsh.exe' 'wlan show networks mode=bssid' -Cancelable
}

function ConvertFrom-IPv4Number([uint32]$number) {
    [IPAddress]::Parse((($number -shr 24), (($number -shr 16) -band 255),
        (($number -shr 8) -band 255), ($number -band 255) -join '.'))
}
function ConvertTo-IPv4Number([IPAddress]$address) {
    $octets = $address.GetAddressBytes()
    [uint32](([uint64]$octets[0] -shl 24) + ([uint32]$octets[1] -shl 16) +
        ([uint32]$octets[2] -shl 8) + $octets[3])
}
function Get-MossSubnet {
    foreach ($adapter in [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces()) {
        if ($adapter.OperationalStatus -ne 'Up' -or $adapter.NetworkInterfaceType -in 'Loopback','Tunnel') { continue }
        $config = $adapter.GetIPProperties()
        foreach ($unicast in $config.UnicastAddresses) {
            if ($unicast.Address.AddressFamily -ne 'InterNetwork' -or
                $unicast.Address.ToString().StartsWith('169.254.') -or -not $unicast.IPv4Mask) { continue }
            $ip = ConvertTo-IPv4Number $unicast.Address
            $mask = ConvertTo-IPv4Number $unicast.IPv4Mask
            $network = $ip -band $mask
            $broadcast = $network -bor (-bnot $mask)
            if ($broadcast -le ($network + 1)) { continue }
            [pscustomobject]@{
                Adapter = $adapter.Name
                LocalAddress = $unicast.Address
                Gateway = ($config.GatewayAddresses | ForEach-Object { $_.Address }) -join ', '
                Network = ConvertFrom-IPv4Number $network
                Broadcast = ConvertFrom-IPv4Number $broadcast
                First = [uint64]$network + 1
                Last = [uint64]$broadcast - 1
            }
        }
    }
}
function Show-NetScan([switch]$Overview) {
    if ((Test-InteractiveMoss) -and -not $Overview) {
        $network = Select-LiveSubnet
        if ($network) { Show-LiveDiscovery 'Network' $network }
        return
    }
    $subnets = @(Get-MossSubnet)
    if (-not $subnets.Count) { throw 'No active IPv4 subnet found.' }
    $options = @(for ($i = 0; $i -lt $subnets.Count; $i++) {
        $subnet = $subnets[$i]
        [pscustomobject]@{ Number = $i + 1; Adapter = $subnet.Adapter; IP = $subnet.LocalAddress
            Gateway = $subnet.Gateway; Range = "$($subnet.Network) - $($subnet.Broadcast)" }
    })
    Show-Table $options
    $selected = Select-Moss $subnets 'Select an authorized local network' { param($item) "$($item.Adapter)  $($item.LocalAddress)" }
    if (-not $selected) { return }
    $active = ($selected.Last - $selected.First) -lt 1022
    $found = @{}
    if ($active) {
        Write-Scan 'Checking local IPv4 hosts with ICMP.'
        for ($first = $selected.First; $first -le $selected.Last; $first += 24) {
            Write-ScanProgress 'Local IPv4 hosts' (($first - $selected.First) / ($selected.Last - $selected.First + 1))
            if (Test-ScanCancelled) { Complete-ScanProgress; Write-Result 'Scan cancelled. Showing partial results.'; break }
            $batch = @(for ($number = $first; $number -le [Math]::Min($first + 23, $selected.Last); $number++) {
                $ip = ConvertFrom-IPv4Number $number
                if ($ip.Equals($selected.LocalAddress)) { continue }
                $ping = New-Object Net.NetworkInformation.Ping
                try {
                    [pscustomobject]@{ Ping = $ping; Task = $ping.SendPingAsync($ip, 450) }
                }
                catch { $ping.Dispose() }
            })
            try {
                foreach ($probe in $batch) {
                    try {
                        $reply = $probe.Task.GetAwaiter().GetResult()
                        if ($reply.Status -eq 'Success') { $found[$reply.Address.ToString()] = "ICMP ($($reply.RoundtripTime) ms)" }
                    }
                    catch [Net.NetworkInformation.PingException] {}
                }
            }
            finally { foreach ($probe in $batch) { $probe.Ping.Dispose() } }
        }
    }
    else { Write-Result 'This subnet exceeds 1,022 hosts. Showing cached IPv4 neighbors.' }
    if ($active -and -not $script:scanCancelled) {
        Write-ScanProgress 'Local IPv4 hosts' 1
        Complete-ScanProgress
    }
    $neighborLines = & (Join-Path ([Environment]::SystemDirectory) 'arp.exe') -a -N $selected.LocalAddress.ToString()
    $macs = @{}
    foreach ($line in $neighborLines) {
        if ($line -match '^\s*(\d+\.\d+\.\d+\.\d+)\s+((?:[0-9a-f]{2}-){5}[0-9a-f]{2})\s+') {
            $ip = $Matches[1]
            $mac = $Matches[2]
            $number = ConvertTo-IPv4Number ([IPAddress]::Parse($ip))
            if ($number -ge $selected.First -and $number -le $selected.Last -and
                ([Convert]::ToInt32($mac.Substring(0, 2), 16) -band 1) -eq 0) {
                $macs[$ip] = $mac
                if (-not $found.ContainsKey($ip)) { $found[$ip] = 'ARP cache' }
            }
        }
    }
    $devices = @(foreach ($ip in ($found.Keys | Sort-Object { ConvertTo-IPv4Number ([IPAddress]::Parse($_)) })) {
        [pscustomobject]@{ IP = $ip; MAC = $macs[$ip]; SeenBy = $found[$ip] }
    })
    Show-Table $devices
}

$wifiCommands = [ordered]@{
    scan = @{ Usage = 'wifi scan'; Description = 'Show nearby SSIDs, BSSIDs, channels, signals and security'; Run = { Show-WifiScan } }
    info = @{ Usage = 'wifi info'; Description = 'Show the current Wi-Fi connection'; Run = { Invoke-MossNative 'netsh.exe' 'wlan show interfaces' } }
    adapters = @{ Usage = 'wifi adapters'; Description = 'Show wireless drivers and radio capabilities'; Run = { Invoke-MossNative 'netsh.exe' 'wlan show drivers' } }
}
$netCommands = [ordered]@{
    info = @{ Usage = 'net info'; Description = 'Show addresses, gateways, DNS and network adapters'; Run = { Invoke-MossNative 'ipconfig.exe' '/all' } }
    scan = @{ Usage = 'net scan'; Description = 'Discover devices on a selected local IPv4 subnet'; Run = { Show-NetScan } }
    ping = @{ Usage = 'net ping <address>'; Description = 'Test connectivity with four ICMP requests'; Run = {
        param($address)
        if ($address -notmatch '^[a-zA-Z0-9:][a-zA-Z0-9._:%-]*$') { throw 'Usage: net ping <IP address or hostname>' }
        Invoke-MossNative 'ping.exe' "-n 4 -w 1000 $address" -Cancelable
    } }
}
$commands['wifi'] = @{ Usage = 'wifi help'; Description = 'Wi-Fi networks, connection and adapters'; Run = { param($argument) Invoke-Module $wifiCommands $argument } }
$commands['net'] = @{ Usage = 'net help'; Description = 'Local network and connectivity tools'; Run = { param($argument) Invoke-Module $netCommands $argument } }
