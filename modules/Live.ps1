function Select-LiveSubnet($prompt = 'Select an authorized local network', [switch]$AllowMissing) {
    $subnets = @(Get-MossSubnet | Sort-Object @{ Expression = { [bool]$_.Gateway }; Descending = $true }, Adapter)
    if (-not $subnets.Count) {
        if (-not $AllowMissing) { throw 'No active IPv4 subnet found.' }
        Write-Result 'No active IPv4 subnet found. Scanning local hardware.'
        return
    }
    Select-Moss $subnets $prompt {
        param($item)
        "$($item.Adapter)  $($item.LocalAddress)  ($($item.Network) - $($item.Broadcast))"
    }
}

function Show-LiveDiscovery([string[]]$sources, $subnet, [switch]$SaveDevices) {
    $state = [hashtable]::Synchronized(@{ Stop = $false })
    $workers = @()
    $rows = New-Object 'Collections.Specialized.OrderedDictionary'
    $selected = 0
    $preview = $null
    $previewSize = 5
    $height = [Math]::Max(1, [Math]::Min(10, [Console]::WindowHeight - 10))
    $screenRows = 3 + $height + $previewSize
    $workerSource = [IO.File]::ReadAllText((Join-Path $moduleFolder 'LiveWorker.ps1'))
    try {
        foreach ($source in $sources) {
            $worker = [PowerShell]::Create()
            $workers += $worker
            $null = $worker.AddScript($workerSource).AddArgument($source).AddArgument($subnet).
                AddArgument($moduleFolder).AddArgument($state)
            $null = $worker.BeginInvoke()
        }

        for ($i = 0; $i -lt $screenRows; $i++) { Write-Host '' }
        $top = [Math]::Max(0, [Console]::CursorTop - $screenRows)
        $previousFrame = ''
        while (-not $state.Stop) {
            # Keep rows in first-seen order so new results don't move the selection.
            $selectedKey = if ($rows.Count) { $rows[$selected].Key }
            $latest = @{}
            foreach ($source in $sources) {
                foreach ($entry in $state["items-$source"]) {
                    if ($entry) { $latest[$entry.Key] = $entry }
                }
            }
            foreach ($key in @($rows.Keys)) {
                if (-not $latest.ContainsKey($key)) { $rows.Remove($key) }
            }
            foreach ($key in @($rows.Keys)) { $rows[$key] = $latest[$key] }
            foreach ($source in $sources) {
                foreach ($entry in $state["items-$source"]) {
                    if ($entry -and -not $rows.Contains($entry.Key)) { $rows.Add($entry.Key, $entry) }
                }
            }

            if ($selectedKey -and $rows.Contains($selectedKey)) { $selected = [Array]::IndexOf(@($rows.Keys), $selectedKey) }
            $selected = [Math]::Min($selected, [Math]::Max(0, $rows.Count - 1))
            $page = $selected - ($selected % $height)
            $status = @($sources | ForEach-Object { if ($state["status-$_"]) { $state["status-$_"] } })
            $lines = @(
                @{ Text = "  LIVE  |  $($sources -join ' + ')  |  $($rows.Count) results"; Color = 'Green' }
                @{ Text = '  Up/Down moves  |  Enter inspects  |  Esc stops'; Color = 'Cyan' }
                @{ Text = '  ' + ($status -join '  |  '); Color = 'DarkGray' }
            )
            for ($i = 0; $i -lt $height; $i++) {
                $index = $page + $i
                $text = ''
                $color = 'Green'
                if ($index -lt $rows.Count) {
                    $prefix = ' '
                    if ($index -eq $selected) { $prefix = '>'; $color = 'Cyan' }
                    $text = ' {0} {1,3}  {2}' -f $prefix, ($index + 1), $rows[$index].Label
                }
                $lines += @{ Text = $text; Color = $color }
            }
            $details = @()
            if ($preview -and $rows.Contains($preview)) { $details = @($rows[$preview].Detail) }
            for ($i = 0; $i -lt $previewSize; $i++) {
                $lines += @{ Text = if ($i -lt $details.Count) { "   $($details[$i])" } else { '' }; Color = 'DarkGreen' }
            }
            $width = [Math]::Max(1, [Math]::Min([Console]::WindowWidth, [Console]::BufferWidth) - 1)
            $frame = "$width|" + (($lines | ForEach-Object { "$($_.Color)|$($_.Text)" }) -join "`n")
            if ($frame -ne $previousFrame) {
                [Console]::SetCursorPosition(0, $top)
                foreach ($line in $lines) {
                    $clean = (Get-MossDisplayText $line.Text) -replace '[\x00-\x1f\x7f]', ' '
                    Write-Host $clean.Substring(0, [Math]::Min($width, $clean.Length)).PadRight($width) -ForegroundColor $line.Color
                }
                $top = [Math]::Max(0, [Console]::CursorTop - $screenRows)
                $previousFrame = $frame
            }
            while ([Console]::KeyAvailable) {
                switch ([Console]::ReadKey($true).Key) {
                    'UpArrow' { $selected = [Math]::Max(0, $selected - 1) }
                    'DownArrow' { $selected = [Math]::Min([Math]::Max(0, $rows.Count - 1), $selected + 1) }
                    'PageUp' { $selected = [Math]::Max(0, $selected - $height) }
                    'PageDown' { $selected = [Math]::Min([Math]::Max(0, $rows.Count - 1), $selected + $height) }
                    'Enter' { if ($rows.Count) { $preview = $rows[$selected].Key } }
                    'Escape' { $state.Stop = $true }
                }
            }
            if (-not $state.Stop) { Start-Sleep -Milliseconds 125 }
        }
        $items = @($rows.Values)
        if ($SaveDevices) { Save-MossDiscovery $items }
        foreach ($source in $sources) {
            if ($source -eq 'Bluetooth') { $script:btDevices = @($items | Where-Object Key -like 'bt:*' | ForEach-Object Device) }
            if ($source -eq 'Epson') { $script:projectors = @($items | Where-Object Key -like 'epson:*' | ForEach-Object Device) }
        }
        Write-Result 'Live scan stopped.'
        if ($sources -contains 'Epson' -and $script:projectors.Count) {
            Write-Result 'Type epson connect to select a result, or epson connect <ip>.'
        }
    }
    finally {
        $state.Stop = $true
        foreach ($worker in $workers) {
            try { $worker.Stop() } finally { $worker.Dispose() }
        }
    }
}
