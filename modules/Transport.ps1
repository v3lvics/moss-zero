function Write-MossProtocolEvent([string]$protocol, [string]$activity) {
    if ($script:mossProtocolMonitor) { Write-Result "[$protocol] $activity" }
}

function Open-MossTcp([IPAddress]$address, [int]$port, [string]$protocol, [IPAddress]$localAddress) {
    $tcp = [Net.Sockets.TcpClient]::new($address.AddressFamily)
    try {
        if ($localAddress) { $tcp.Client.Bind([Net.IPEndPoint]::new($localAddress, 0)) }
        $clock = [Diagnostics.Stopwatch]::StartNew()
        $pending = $tcp.ConnectAsync($address, $port)
        while (-not $pending.IsCompleted) {
            if (Test-ScanCancelled) { throw "$protocol cancelled." }
            if ($clock.ElapsedMilliseconds -ge 1800) { throw "$protocol connection timed out." }
            Start-Sleep -Milliseconds 40
        }
        $null = $pending.GetAwaiter().GetResult()
        $tcp.SendTimeout = 2000
        $tcp
    }
    catch {
        $tcp.Dispose()
        throw
    }
}

function Read-MossCrFrame($tcp, [string]$protocol) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $socket = $tcp.Client
    $stream = $tcp.GetStream()
    $bytes = New-Object 'Collections.Generic.List[byte]'
    while ($bytes.Count -lt 1024) {
        if (Test-ScanCancelled) { throw "$protocol cancelled." }
        $remaining = 2200 - [int]$clock.ElapsedMilliseconds
        if ($remaining -le 0) { throw "$protocol response timed out." }
        if (-not $socket.Poll(([Math]::Min(40, $remaining) * 1000), [Net.Sockets.SelectMode]::SelectRead)) { continue }
        $value = $stream.ReadByte()
        if ($value -eq 13) { return [Text.Encoding]::UTF8.GetString($bytes.ToArray()) }
        if ($value -lt 0) { throw "$protocol peer closed the connection." }
        if ($value -eq 10 -and -not $bytes.Count) { continue }
        $bytes.Add([byte]$value)
    }
    throw "$protocol response exceeded the frame size limit."
}
