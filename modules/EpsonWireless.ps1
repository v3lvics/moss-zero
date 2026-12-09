function Open-EpsonWifi {
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) {
        throw 'Epson Wi-Fi association requires Windows and a WLAN adapter.'
    }
    if (-not ('MossZero.EpsonWifi' -as [type])) {
        Add-Type -Path (Join-Path $moduleFolder 'EpsonWifi.cs')
    }
    [MossZero.EpsonWifi]::new()
}

function Get-EpsonWifiNetworks($wifi, $adapter) {
    $wifi.Networks($adapter.Id) | Where-Object Ssid | Sort-Object @{
        Expression = { $_.Ssid -match 'epson|iprojection' }; Descending = $true
    }, @{ Expression = 'Signal'; Descending = $true }
}

function Show-EpsonWifi {
    $wifi = Open-EpsonWifi
    try {
        $adapters = @($wifi.Interfaces())
        if (-not $adapters.Count) { Write-Result 'Windows reports no Wi-Fi adapter.'; return }
        foreach ($adapter in $adapters) {
            Write-Section $adapter.Description
            $current = if ($adapter.State -eq 1) { $wifi.CurrentProfile($adapter.Id) }
            if ($current) { Write-Result "Current Wi-Fi profile: $current" }
            else { Write-Result "Windows WLAN state: $(@('not ready','connected','ad hoc','disconnecting','disconnected','associating','discovering','authenticating')[$adapter.State])" }
            $interface = [Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() |
                Where-Object { $_.Id.Trim('{}') -eq $adapter.Id.ToString() } | Select-Object -First 1
            if ($interface -and $adapter.State -eq 1) {
                $addresses = @($interface.GetIPProperties().UnicastAddresses |
                    Where-Object { $_.Address.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork } |
                    ForEach-Object { $_.Address.ToString() })
                if ($addresses.Count) { Write-Result "Adapter IPv4: $($addresses -join ', ')" }
                if (-not ($addresses | Where-Object { $_ -notlike '169.254.*' })) {
                    Write-Result 'No assigned non-link-local IPv4 address. If the projector expects DHCP, check its network settings and wait for an address.'
                }
            }
            Show-Table @(foreach ($network in (Get-EpsonWifiNetworks $wifi $adapter)) {
                [pscustomobject]@{
                    SSID = $network.Ssid; Signal = "$($network.Signal)%"; Profile = $network.Profile
                    Hint = if ($network.Ssid -match 'epson|iprojection') { 'Possible Epson network' }
                }
            })
        }
    }
    finally { $wifi.Dispose() }
    Write-Result 'An SSID identifies a wireless network. Check the projector screen for its connection mode, SSID and IP.'
}

function Wait-EpsonWifi($wifi, $adapter, [string]$profile) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($clock.Elapsed.TotalSeconds -lt 15) {
        if (Test-ScanCancelled) { throw 'Stopped waiting for Windows Wi-Fi. Use epson wifi restore to restore the prior connection.' }
        $current = $wifi.Interfaces() | Where-Object Id -eq $adapter.Id | Select-Object -First 1
        if (-not $current) { throw 'The selected Wi-Fi adapter is no longer available.' }
        if ($profile -and $current.State -eq 1 -and $wifi.CurrentProfile($adapter.Id) -ceq $profile) { return }
        if (-not $profile -and $current.State -eq 4) { return }
        Start-Sleep -Milliseconds 300
    }
    throw 'Windows did not confirm the requested Wi-Fi state. Check the saved profile and signal, or run epson wifi restore.'
}

function Invoke-EpsonWifi($argument) {
    if (-not $argument) { Show-EpsonWifi; return }
    if ($argument -notin 'join','restore') { throw 'Usage: epson wifi [join|restore]' }
    if (-not (Test-InteractiveMoss)) { throw 'Wi-Fi changes require an interactive CMD window.' }
    $wifi = Open-EpsonWifi
    try {
        if ($argument -eq 'restore') {
            $saved = $script:epsonPreviousWifi
            if (-not $saved) { throw 'There is no prior Wi-Fi connection saved in this Moss Zero session.' }
            $target = if ($saved.Profile) { "restore Wi-Fi profile $($saved.Profile)" } else { 'disconnect Wi-Fi' }
            if (-not (Confirm-Moss "Use $($saved.Adapter.Description) to $target?")) { return }
            if ($saved.Profile) { $wifi.Connect($saved.Adapter.Id, $saved.Profile) }
            else { $wifi.Disconnect($saved.Adapter.Id) }
            Disconnect-Epson -Quiet
            Wait-EpsonWifi $wifi $saved.Adapter $saved.Profile
            $script:epsonPreviousWifi = $null
            Write-Result 'Previous Wi-Fi state restored.'
            return
        }

        if ($script:epsonPreviousWifi) { throw 'Restore the previous Wi-Fi connection before switching again.' }
        $adapter = Select-Moss @($wifi.Interfaces()) 'Choose a Windows Wi-Fi adapter' { param($item) $item.Description }
        if (-not $adapter) { return }
        if ($adapter.State -notin 1,4) { throw 'Wait for Windows to finish changing Wi-Fi state, then try again.' }
        $previous = if ($adapter.State -eq 1) { $wifi.CurrentProfile($adapter.Id) }
        if ($adapter.State -eq 1 -and -not $previous) { throw 'Windows did not identify a restorable current Wi-Fi profile.' }
        $networks = @(Get-EpsonWifiNetworks $wifi $adapter | Where-Object { $_.Connectable -and $_.Profile })
        if (-not $networks.Count) {
            throw 'Windows has no connectable saved profile in range. Join the authorized network in Windows once to save its profile.'
        }
        $chosen = Select-Moss $networks 'Select the authorized Wi-Fi network shown on the projector' {
            param($item) "$($item.Ssid)  [$($item.Profile)]  $($item.Signal)%"
        }
        if (-not $chosen) { return }
        if ($chosen.Profile -ceq $previous) { Write-Result 'Windows is already connected to that profile.'; return }
        if (-not (Confirm-Moss "Switch $($adapter.Description) to $($chosen.Ssid)?")) { return }
        $currentAdapter = $wifi.Interfaces() | Where-Object Id -eq $adapter.Id | Select-Object -First 1
        if (-not $currentAdapter -or $currentAdapter.State -ne $adapter.State -or
            ($adapter.State -eq 1 -and $wifi.CurrentProfile($adapter.Id) -cne $previous)) {
            throw 'The Wi-Fi connection changed while you were choosing a network. Run epson wifi join again.'
        }
        $wifi.Connect($adapter.Id, $chosen.Profile)
        Disconnect-Epson -Quiet
        $script:epsonPreviousWifi = @{ Adapter = $adapter; Profile = $previous }
        Wait-EpsonWifi $wifi $adapter $chosen.Profile
        Write-Result 'Wi-Fi connected. Use epson diagnose <ip> to check the projector. Use epson wifi restore before closing Moss Zero.'
    }
    finally { $wifi.Dispose() }
}
