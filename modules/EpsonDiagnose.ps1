function Get-EpsonWebUri([IPAddress]$ip, [string]$endpoint) {
    $parts = $endpoint -split ':', 2
    $uri = [UriBuilder]::new($parts[0], $ip.ToString())
    if ($parts.Count -eq 2) {
        $port = [int]$parts[1]
        if ($port -lt 1 -or $port -gt 65535) { throw 'Enter a Web API port between 1 and 65535.' }
        $uri.Port = $port
    }
    $uri.Path = '/api/v01/control/escvp21'
    $uri.Uri.AbsoluteUri
}

function Show-EpsonReachabilityError($record) {
    if ($script:scanCancelled) { Write-Result 'Diagnosis cancelled.'; return }
    $failure = $record.Exception.GetBaseException()
    if ($failure -is [Net.Sockets.SocketException]) {
        switch ($failure.SocketErrorCode) {
            'ConnectionRefused' { Write-Result 'TCP 4352 was refused. Check that PJLink is enabled on the projector.'; return }
            { $_ -in 'NetworkUnreachable','HostUnreachable','AddressNotAvailable' } {
                Write-Result 'Windows could not route to the IP. Check the projector IP, connection mode and PC adapter.'
                return
            }
        }
    }
    Write-Result $record.Exception.Message
    Write-Result 'Check projector standby/network settings, the displayed IP, and whether the network permits device-to-device traffic.'
}

function Show-EpsonDiagnosis($argument) {
    $parts = "$argument".Trim() -split '\s+', 2
    $ip = $null
    if (($parts[0] -and -not [IPAddress]::TryParse($parts[0], [ref]$ip)) -or
        ($parts.Count -eq 2 -and $parts[1] -notmatch '^https?(?::[0-9]{1,5})?$')) {
        throw 'Usage: epson diagnose [ip] [http|https[:port]]'
    }
    $webUri = if ($parts.Count -eq 2) { Get-EpsonWebUri $ip $parts[1] }
    try { Show-EpsonWifi }
    catch { Write-Result "Wi-Fi details unavailable: $($_.Exception.GetBaseException().Message)" }
    Write-Section 'Projector connection mode'
    Write-Result 'Quick / Simple AP: confirm the projector supports this mode and join the exact SSID shown on its network screen.'
    Write-Result 'Advanced / Infrastructure: connect the PC and projector to the same reachable network. Guest isolation or a separate VLAN can block access.'
    if (-not $ip) {
        Write-Result 'Enter the projector IP shown on its screen: epson diagnose <ip>. Use epson wifi join for a Windows-saved Wi-Fi profile.'
        return
    }

    Write-Section "Projector $ip"
    if ($ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork) {
        $number = ConvertTo-IPv4Number $ip
        $local = @(Get-MossSubnet | Where-Object { $number -ge $_.First -and $number -le $_.Last })
        foreach ($network in $local) { Write-Result "Matching local subnet: $($network.Adapter) ($($network.LocalAddress))" }
        if (-not $local.Count) { Write-Result 'No matching active IPv4 subnet found. Windows may use a gateway or a direct link.' }
    }

    $tcp = $null
    $greeting = $null
    try {
        $tcp = Open-MossTcp $ip 4352 'PJLink'
        Write-Result 'TCP 4352 is reachable.'
        $greeting = Read-MossCrFrame $tcp 'PJLink'
        if ($greeting -match '^PJLINK (1 [0-9a-f]{8}|2 [0-9a-f]{32})$') {
            Write-Result 'PJLink requires a password. Use epson connect <ip> to authenticate and confirm the model and controls.'
        }
        elseif ($greeting -ne 'PJLINK 0') {
            Write-Result 'The endpoint did not send a recognized PJLink greeting.'
        }
    }
    catch { Show-EpsonReachabilityError $_ }
    finally { if ($tcp) { $tcp.Dispose() } }
    if ($script:scanCancelled) { return }

    if ($greeting -eq 'PJLINK 0') {
        try {
            $identity = Invoke-PjLink @{ IP = $ip; Password = $null } '%1INF1 ?', '%1INF2 ?', '%1CLSS ?' -Optional
            Write-Result 'PJLink did not request a password.'
            if ($identity['%1INF1']) { Write-Result "Manufacturer: $($identity['%1INF1'])" }
            if ($identity['%1INF2']) { Write-Result "Model: $($identity['%1INF2'])" }
            if ($identity['%1CLSS'] -match '^[12]$') { Write-Result "PJLink class: $($identity['%1CLSS'])" }
        }
        catch { Show-EpsonReachabilityError $_ }
    }
    if ($script:scanCancelled) { return }

    if ($webUri) {
        try {
            $null = Read-EpsonWebState @{ WebUri = $webUri } 'PWR' '0[0-5]'
            Write-Result 'The configured Epson Web API returned a valid ESC/VP21 power response.'
            Write-Result 'Use epson connect <ip> web <http|https[:port]> with this endpoint to open its remote.'
        }
        catch {
            Write-Result "Epson Web API probe: $($_.Exception.Message)"
            if ($_.Exception.Message -like '*HTTP 401*') {
                Write-Result 'Use epson connect <ip> web <http|https[:port]> to enter the Web Control password safely.'
            }
            else {
                Write-Result 'Verify this model supports the Epson Web API and uses the selected scheme and port. For HTTPS, check certificate trust and the configured endpoint identity.'
            }
        }
    }
    else { Write-Result 'For a documented Epson Web API endpoint, add http or https[:port] to diagnose it.' }
    Write-Result 'iProjection, Basic Control and ESC/VP.net support depends on the model. Consult its manual for the enabled control interfaces.'
}
