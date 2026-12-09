function ConvertTo-PjHex([byte[]]$bytes) {
    [BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant()
}
function Get-PjAuthPrefix($greeting, [Security.SecureString]$password) {
    if ($greeting -eq 'PJLINK 0') { return '' }
    if ($greeting -notmatch '^PJLINK (1 [0-9a-f]{8}|2 [0-9a-f]{32})$') { throw 'Unrecognized PJLink greeting.' }
    if (-not $password) { throw 'PJLink password required.' }
    $challenge = $greeting.Substring(9)
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($password)
    try {
        $secret = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
        if ($greeting.StartsWith('PJLINK 1 ', [StringComparison]::OrdinalIgnoreCase)) {
            $hash = [Security.Cryptography.MD5]::Create()
            $prefix = ''
        }
        else {
            $nonce = New-Object byte[] 16
            $random = [Security.Cryptography.RandomNumberGenerator]::Create()
            try { $random.GetBytes($nonce) } finally { $random.Dispose() }
            $prefix = ConvertTo-PjHex $nonce
            $mixed = New-Object byte[] 16
            for ($i = 0; $i -lt 16; $i++) {
                $mixed[$i] = $nonce[$i] -bxor [Convert]::ToByte($challenge.Substring($i * 2, 2), 16)
            }
            $challenge = ConvertTo-PjHex $mixed
            $hash = [Security.Cryptography.SHA256]::Create()
        }
        try {
            $material = [Text.Encoding]::UTF8.GetBytes($challenge + $secret)
            $prefix + (ConvertTo-PjHex ($hash.ComputeHash($material)))
        }
        finally {
            if ($material) { [Array]::Clear($material, 0, $material.Length) }
            $hash.Dispose()
        }
    }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer) }
}
function Invoke-PjLink($session, [string[]]$requests, [switch]$Optional, [switch]$Prompt) {
    $tcp = $null
    try {
        Write-MossProtocolEvent 'PJLink' 'Opening TCP connection'
        $tcp = Open-MossTcp $session.IP 4352 'PJLink' $session.LocalAddress
        $stream = $tcp.GetStream()
        $greeting = Read-MossCrFrame $tcp 'PJLink'
        Write-MossProtocolEvent 'PJLink' 'Received greeting'
        if ($greeting -match '^PJLINK [12] ' -and -not $session.Password -and $Prompt) {
            if ([Console]::IsInputRedirected) { throw 'Enter the PJLink password from an interactive CMD window.' }
            $tcp.Dispose()
            $session.Password = Read-Host 'PJLink password' -AsSecureString
            if (-not $session.Password.Length) { throw 'PJLink requires a password.' }
            return Invoke-PjLink $session $requests -Optional:$Optional
        }
        $prefix = Get-PjAuthPrefix $greeting $session.Password
        $result = @{}
        foreach ($request in $requests) {
            if (Test-ScanCancelled) { throw 'PJLink cancelled.' }
            $key = ($request -split ' ', 2)[0]
            Write-MossProtocolEvent 'PJLink' "Sending $key"
            $data = [Text.Encoding]::ASCII.GetBytes("$prefix$request`r")
            try { $stream.Write($data, 0, $data.Length) }
            finally { [Array]::Clear($data, 0, $data.Length) }
            $prefix = ''
            $reply = Read-MossCrFrame $tcp 'PJLink'
            Write-MossProtocolEvent 'PJLink' "Received response for $key"
            if ($reply -eq 'PJLINK ERRA') { throw 'PJLink rejected the password.' }
            if (-not $reply.StartsWith("$key=", [StringComparison]::OrdinalIgnoreCase)) { throw 'Unexpected PJLink response.' }
            $value = $reply.Substring($key.Length + 1)
            if ($value -match '^ERR[1-4]$') {
                if ($Optional) { continue }
                $reasons = @{ ERR1 = 'Unsupported'; ERR2 = 'Invalid setting'; ERR3 = 'Unavailable in the current state'; ERR4 = 'Projector failure' }
                throw "$($reasons[$value]) ($value)."
            }
            if (-not $request.EndsWith(' ?') -and $value -ne 'OK') { throw 'Projector did not acknowledge the setting.' }
            $session.Authenticated = $greeting -match '^PJLINK [12] '
            $result[$key] = $value
        }
        $result
    }
    catch {
        Write-MossProtocolEvent 'PJLink' 'Exchange failed'
        throw
    }
    finally { if ($tcp) { $tcp.Dispose() } }
}
function Invoke-EpsonWeb($session, $command) {
    $uri = [Uri]($session.WebUri + '?cmd=' + [Uri]::EscapeDataString($command).Replace('%20', '+'))
    $request = [Net.HttpWebRequest][Net.WebRequest]::Create($uri)
    $request.Proxy = $null
    $request.AllowAutoRedirect = $false
    $request.Timeout = 2100
    $request.ReadWriteTimeout = 2100
    if ($session.WebPassword) {
        $credentials = New-Object Net.CredentialCache
        $credentials.Add([Uri]$session.WebUri, 'Digest', [Net.NetworkCredential]::new('EPSONWEB', $session.WebPassword))
        $request.Credentials = $credentials
    }
    try {
        Write-MossProtocolEvent 'Epson Web API' 'Sending HTTP request'
        $response = $request.GetResponse()
        Write-MossProtocolEvent 'Epson Web API' "Received HTTP $([int]$response.StatusCode)"
        try {
            if ([int]$response.StatusCode -ne 200) { throw "Epson Web API returned HTTP $([int]$response.StatusCode)." }
            $reader = [IO.StreamReader]::new($response.GetResponseStream())
            $buffer = New-Object char[] 1024
            try {
                $read = $reader.ReadBlock($buffer, 0, $buffer.Length)
                if ($read -eq $buffer.Length) { throw 'Unexpected Epson Web API response length.' }
                $reply = [string]::new($buffer, 0, $read).Trim()
            }
            finally { $reader.Dispose() }
            if ($reply -match '(?im)^\s*ERR(?:[0-9]+)?\b' -or ($command -notlike '*?' -and $reply -notin '', ':', 'OK')) {
                throw 'Epson Web API did not accept the command.'
            }
            $reply
        }
        finally { $response.Dispose() }
    }
    catch [Net.WebException] {
        $errorResponse = $_.Exception.Response
        if ($errorResponse) {
            $code = [int]$errorResponse.StatusCode
            $errorResponse.Dispose()
            Write-MossProtocolEvent 'Epson Web API' "Received HTTP $code"
            if ($code -eq 401) { throw 'Epson Web API authentication required or rejected (HTTP 401).' }
            throw "Epson Web API returned HTTP $code."
        }
        throw
    }
}
function Get-EpsonCapabilities($session) {
    if (-not $session.WebUri) { return }
    $session.Freeze = $false
    $session.Volume = $false
    try {
        $session.Freeze = (Invoke-EpsonWeb $session 'FREEZE?') -match '(?im)^(?:FREEZE=)?(?:ON|OFF)\s*:?$'
    }
    catch {
        if ($_.Exception.Message -like '*HTTP 401*' -and -not $session.WebPassword -and -not [Console]::IsInputRedirected) {
            $session.WebPassword = Read-Host 'Epson Web Control password' -AsSecureString
            try { $session.Freeze = (Invoke-EpsonWeb $session 'FREEZE?') -match '(?im)^(?:FREEZE=)?(?:ON|OFF)\s*:?$' }
            catch { Write-Result $_.Exception.Message }
        }
        elseif ($_.Exception.Message -notlike '*did not accept*') { Write-Result $_.Exception.Message }
    }
    try { $session.Volume = (Invoke-EpsonWeb $session 'VOL?') -match '(?im)^(?:VOL=)?\d+\s*:?$' }
    catch {
        if ($_.Exception.Message -notlike '*did not accept*') { Write-Result $_.Exception.Message }
    }
}
function Read-EpsonWebState($session, [string]$name, [string]$format, [switch]$Optional) {
    try { $reply = Invoke-EpsonWeb $session "${name}?" }
    catch {
        if ($Optional -and $_.Exception.Message -eq 'Epson Web API did not accept the command.') { return }
        throw
    }
    if ($reply -match "^$name=($format)[\s]*:?$") { return $Matches[1] }
    if (-not $Optional) { throw "Epson Web API returned an invalid $name response. Check that the selected model and endpoint support ESC/VP21." }
}

function Initialize-EpsonWebRemote($session) {
    try { $null = Read-EpsonWebState $session 'PWR' '0[0-5]' }
    catch {
        if ($_.Exception.Message -notlike '*HTTP 401*') { throw }
        if ([Console]::IsInputRedirected) { throw 'Enter the Epson Web Control password from an interactive CMD window.' }
        $session.WebPassword = Read-Host 'Epson Web Control password' -AsSecureString
        if (-not $session.WebPassword.Length) { throw 'The Epson Web Control password is required.' }
        $null = Read-EpsonWebState $session 'PWR' '0[0-5]'
    }
    $session.Power = $true
    $session.Mute = [bool](Read-EpsonWebState $session 'MUTE' 'ON|OFF' -Optional)
    $session.Freeze = [bool](Read-EpsonWebState $session 'FREEZE' 'ON|OFF' -Optional)
    $session.Volume = [bool](Read-EpsonWebState $session 'VOL' '\d+' -Optional)
    $session.Authenticated = [bool]$session.WebPassword
    $session.Model = 'Web API'
}

function Connect-Epson($argument) {
    $parts = "$argument".Trim() -split '\s+', 2
    $target = $parts[0]
    if (-not $target -and $script:projectors.Count) {
        $entry = Select-Moss $script:projectors 'Select a projector from the last scan' { param($item) "$($item.IP)  $($item.Model)" }
        if (-not $entry) { return }
        $target = $entry.IP
    }
    $ip = $null
    $endpoint = if ($parts.Count -gt 1) { $parts[1] }
    $webOnly = $endpoint -match '^web\s+'
    if ($webOnly) { $endpoint = $endpoint -replace '^web\s+', '' }
    if (-not $target -or -not [IPAddress]::TryParse($target, [ref]$ip) -or
        ($endpoint -and $endpoint -notmatch '^https?(?::[0-9]{1,5})?$')) {
        throw 'Usage: epson connect <ip> [[web] http|https[:port]]'
    }
    $webUri = if ($endpoint) { Get-EpsonWebUri $ip $endpoint }
    $session = @{ IP = $ip; Password = $null; Power = $false; Mute = $false; WebOnly = $webOnly
        Inputs = @(); InputClass = '1'; WebUri = $webUri; WebPassword = $null; Freeze = $false; Volume = $false }
    try {
        if ($webOnly) { Initialize-EpsonWebRemote $session }
        else {
            $identity = Invoke-PjLink $session '%1INF1 ?', '%1INF2 ?', '%1NAME ?', '%1CLSS ?' -Optional -Prompt
            if ($identity['%1INF1'] -notmatch '\bEPSON\b') { throw 'PJLink did not identify this projector as Epson.' }
            $session.Model = $identity['%1INF2']
            $session.Name = $identity['%1NAME']
            $session.Class = $identity['%1CLSS']
            $probe = Invoke-PjLink $session '%1POWR ?', '%1AVMT ?', '%1INST ?' -Optional
            $session.Power = $probe['%1POWR'] -match '^[0-3]$'
            $session.Mute = $probe['%1AVMT'] -match '^[123][01]$'
            $session.Inputs = @($probe['%1INST'] -split '\s+' | Where-Object { $_ -match '^[1-6][1-9]$' })
            if ($session.Class -eq '2') {
                $probe = Invoke-PjLink $session '%2INST ?' -Optional
                $classTwo = @($probe['%2INST'] -split '\s+' | Where-Object { $_ -match '^[1-6][1-9A-Z]$' })
                if ($classTwo.Count) { $session.Inputs = $classTwo; $session.InputClass = '2' }
            }
            if ($session.WebUri) { Get-EpsonCapabilities $session }
        }
    }
    catch {
        if ($session.Password) { $session.Password.Dispose() }
        if ($session.WebPassword) { $session.WebPassword.Dispose() }
        throw
    }
    Disconnect-Epson -Quiet
    $script:projector = $session
    Show-EpsonInfo
}
function Disconnect-Epson([switch]$Quiet) {
    if ($script:projector) {
        foreach ($field in 'Password', 'WebPassword') {
            if ($script:projector[$field]) { $script:projector[$field].Dispose() }
        }
        $script:projector = $null
    }
    if (-not $Quiet) { Write-Result 'Projector selection cleared.' }
}
function Get-EpsonSession {
    if (-not $script:projector) { throw 'Select an authorized Epson projector with epson connect <ip>.' }
    $script:projector
}
function Get-EpsonControls($session) {
    if ($session.Power) { 'on'; 'off' }
    if ($session.Mute) { 'mute'; 'unmute' }
    if ($session.Inputs.Count) { 'input' }
    if ($session.Freeze) { 'freeze'; 'unfreeze' }
    if ($session.Volume) { 'volume' }
}
function Show-EpsonInfo {
    $session = Get-EpsonSession
    Write-Result "Epson $($session.Model) at $($session.IP)"
    if ($session.Name) { Write-Result "Name: $($session.Name)" }
    if ($session.WebOnly) { Write-Result 'Control interface: Epson Web API (ESC/VP21)' }
    else { Write-Result "PJLink class: $($session.Class)" }
    Write-Result "Available controls: $((Get-EpsonControls $session) -join ', ')"
}
function Show-EpsonStatus {
    $session = Get-EpsonSession
    if ($session.WebOnly) {
        $states = @{ '00' = 'Standby'; '01' = 'On'; '02' = 'Warming'; '03' = 'Cooling'; '04' = 'Standby (04)'; '05' = 'Standby (05)' }
        $power = Read-EpsonWebState $session 'PWR' '0[0-5]'
        Write-Result "Power: $($states[$power])"
        if ($session.Mute) { Write-Result "AV mute: $(Read-EpsonWebState $session 'MUTE' 'ON|OFF')" }
        if ($session.Freeze) { Write-Result "Freeze: $(Read-EpsonWebState $session 'FREEZE' 'ON|OFF')" }
        if ($session.Volume) { Write-Result "Volume: $(Read-EpsonWebState $session 'VOL' '\d+')" }
        return
    }
    $inputKey = "%$($session.InputClass)INPT"
    $status = Invoke-PjLink $session '%1POWR ?', "$inputKey ?", '%1AVMT ?', '%1ERST ?' -Optional
    $powerStates = @{ '0' = 'Standby'; '1' = 'On'; '2' = 'Cooling'; '3' = 'Warming' }
    if ($status['%1POWR'] -in '0','1','2','3') { Write-Result "Power: $($powerStates[$status['%1POWR']])" }
    if ($status[$inputKey]) { Write-Result "Input: $($status[$inputKey])" }
    if ($status['%1AVMT']) { Write-Result "AV mute: $($status['%1AVMT']) (last digit: 0 off, 1 on)" }
    if ($status['%1ERST'] -match '^[012]{6}$') {
        $labels = 'Fan','Lamp','Temperature','Cover','Filter','Other'
        $states = 'OK','Warning','Error'
        $summary = for ($i = 0; $i -lt $labels.Count; $i++) {
            '{0} {1}' -f $labels[$i], $states[[int]::Parse($status['%1ERST'].Substring($i, 1))]
        }
        Write-Result ('Operational status: ' + ($summary -join ', '))
    }
    if (-not $status.Count) { Write-Result 'Status is unavailable in the current projector state.' }
}
function Set-EpsonControl($verb, $argument) {
    $session = Get-EpsonSession
    if ($verb -notin (Get-EpsonControls $session)) {
        throw "The selected projector did not confirm support for $verb. For freeze or volume, try connecting with its Web API enabled and the projector on."
    }
    $pj = @{ on = '%1POWR 1'; off = '%1POWR 0'; mute = '%1AVMT 31'; unmute = '%1AVMT 30' }
    if ($verb -eq 'off' -and -not (Confirm-Moss "Turn off Epson $($session.Model) at $($session.IP)?")) {
        Write-Result 'Power off cancelled.'
        return
    }
    if ($pj.ContainsKey($verb)) {
        if ($session.WebOnly) {
            $web = @{ on = 'PWR ON'; off = 'PWR OFF'; mute = 'MUTE ON'; unmute = 'MUTE OFF' }
            $null = Invoke-EpsonWeb $session $web[$verb]
        }
        else { $null = Invoke-PjLink $session $pj[$verb] }
    }
    elseif ($verb -eq 'input') {
        $types = @{ '1' = 'RGB'; '2' = 'Video'; '3' = 'Digital'; '4' = 'Storage'; '5' = 'Network'; '6' = 'Internal' }
        Show-Table @(for ($i = 0; $i -lt $session.Inputs.Count; $i++) {
            $code = $session.Inputs[$i]
            [pscustomobject]@{ Number = $i + 1; Code = $code; Type = $types[$code.Substring(0, 1)] }
        })
        $code = Select-Moss $session.Inputs 'Projector input' { param($item) "$item  $($types[$item.Substring(0, 1)])" }
        if (-not $code) { return }
        $null = Invoke-PjLink $session "%$($session.InputClass)INPT $code"
    }
    elseif ($verb -eq 'volume') {
        if (-not $argument) {
            Write-Result ("Current volume: " + (Invoke-EpsonWeb $session 'VOL?'))
            $argument = Read-Moss 'Volume up/down (Enter cancels): '
            if (-not $argument) { return }
        }
        $direction = @{ up = 'INC'; down = 'DEC' }[$argument.Trim()]
        if (-not $direction) { throw 'Usage: epson volume [up|down]' }
        $null = Invoke-EpsonWeb $session "VOL $direction"
    }
    else {
        $setting = if ($verb -eq 'freeze') { 'ON' } else { 'OFF' }
        $null = Invoke-EpsonWeb $session "FREEZE $setting"
    }
    Write-Result 'Projector acknowledged the command.'
}
function Show-EpsonRemote {
    $session = Get-EpsonSession
    $entries = @('info', 'status') + @(Get-EpsonControls $session)
    while ($true) {
        if (-not (Test-InteractiveMoss)) {
            Write-Section "Epson remote - $($session.Model)"
            for ($i = 0; $i -lt $entries.Count; $i++) { Write-Result ('  {0}. {1}' -f ($i + 1), $entries[$i]) }
        }
        try {
            $entry = Select-Moss $entries "Epson remote - $($session.Model)" { param($item) $item }
            if (-not $entry) { return }
            Invoke-Module $epsonCommands $entry
        }
        catch { Write-Host $_.Exception.Message -ForegroundColor Yellow }
    }
}
function Find-EpsonProjectors {
    if (Test-InteractiveMoss) {
        $network = Select-LiveSubnet
        if ($network) {
            Show-LiveDiscovery 'Epson' $network
            if (-not $script:projectors.Count) {
                Write-Result 'Check that PJLink is enabled and the projector is reachable from this network.'
                Write-Result 'If you know its LAN IP address, try epson connect <ip>.'
            }
        }
        return
    }
    $script:projectors = @()
    $subnets = @(Get-MossSubnet)
    if (-not $subnets.Count) { throw 'No active IPv4 subnet found.' }
    Show-Table @(for ($i = 0; $i -lt $subnets.Count; $i++) {
        [pscustomobject]@{ Number = $i + 1; Adapter = $subnets[$i].Adapter; IP = $subnets[$i].LocalAddress
            Gateway = $subnets[$i].Gateway }
    })
    $network = Select-Moss $subnets 'Select an authorized local network' { param($item) "$($item.Adapter)  $($item.LocalAddress)" }
    if (-not $network) { return }
    Write-Scan 'Listening for PJLink Class 2 discovery replies (up to 30 seconds).'
    $udp = [Net.Sockets.UdpClient]::new([Net.IPEndPoint]::new([IPAddress]::Any, 4352))
    $hits = @{}
    try {
        $udp.EnableBroadcast = $true
        $target = [Net.IPEndPoint]::new($network.Broadcast, 4352)
        $start = [Text.Encoding]::ASCII.GetBytes("%2SRCH`r")
        $null = $udp.Send($start, $start.Length, $target)
        $clock = [Diagnostics.Stopwatch]::StartNew()
        while ($clock.Elapsed.TotalSeconds -lt 30) {
            Write-ScanProgress 'PJLink discovery' ($clock.Elapsed.TotalSeconds / 30)
            if (Test-ScanCancelled) { Complete-ScanProgress; Write-Result 'Discovery cancelled.'; return }
            if (-not $udp.Client.Poll(100000, [Net.Sockets.SelectMode]::SelectRead)) { continue }
            $peer = [Net.IPEndPoint]::new([IPAddress]::Any, 0)
            $packet = $udp.Receive([ref]$peer)
            $number = ConvertTo-IPv4Number $peer.Address
            if ($number -lt $network.First -or $number -gt $network.Last) { continue }
            if ([Text.Encoding]::ASCII.GetString($packet) -match '^%2ACKN=((?:[0-9a-f]{2}:){5}[0-9a-f]{2})\r$') {
                $hits[$peer.Address.ToString()] = $Matches[1]
            }
        }
    }
    finally { $udp.Dispose() }
    Write-ScanProgress 'PJLink discovery' 1
    Complete-ScanProgress

    foreach ($address in ($hits.Keys | Sort-Object)) {
        if (Test-ScanCancelled) { Write-Result 'Identification cancelled. Showing partial results.'; break }
        try {
            $probe = @{ IP = [IPAddress]::Parse($address); Password = $null }
            $identity = Invoke-PjLink $probe '%1INF1 ?', '%1INF2 ?' -Optional
            if ($identity['%1INF1'] -notmatch '\bEpson\b') { continue }
            $model = $identity['%1INF2']
        }
        catch { $model = 'PJLink responder (Epson model unverified)' }
        $script:projectors += [pscustomobject]@{ Number = $script:projectors.Count + 1
            IP = $address; MAC = $hits[$address]; Model = $model }
    }
    if ((Test-InteractiveMoss) -and $script:projectors.Count -and -not $script:scanCancelled) {
        $chosen = Select-Moss $script:projectors 'Discovered projectors' { param($item) "$($item.IP)  $($item.Model)" }
        if ($chosen) {
            Show-Table @($chosen)
            if (Confirm-Moss "Connect to $($chosen.IP)?") { Connect-Epson $chosen.IP }
        }
    }
    else { Show-Table $script:projectors }
    Write-Result 'Use epson connect <ip> for manual entry, including PJLink Class 1.'
}

$epsonCommands = [ordered]@{
    diagnose = @{ Usage = 'epson diagnose [ip] [web]'; Description = 'Check Wi-Fi, reachability and projector protocols'; Run = { param($argument) Show-EpsonDiagnosis $argument } }
    wifi = @{ Usage = 'epson wifi [join|restore]'; Description = 'Inspect or switch Wi-Fi using Windows profiles'; Run = { param($argument) Invoke-EpsonWifi $argument } }
    scan = @{ Usage = 'epson scan'; Description = 'Discover Epson and unverified PJLink Class 2 responders'; Run = { Find-EpsonProjectors } }
    connect = @{ Usage = 'epson connect <ip> [[web] http|https[:port]]'; Description = 'Connect with PJLink or explicitly select Epson Web API with web'; Run = { param($argument) Connect-Epson $argument } }
    info = @{ Usage = 'epson info'; Description = 'Show model and available controls'; Run = { Show-EpsonInfo } }
    status = @{ Usage = 'epson status'; Description = 'Show power, input, mute and operational status'; Run = { Show-EpsonStatus } }
    on = @{ Usage = 'epson on'; Description = 'Power on'; Run = { Set-EpsonControl 'on' } }
    off = @{ Usage = 'epson off'; Description = 'Power off after confirmation'; Run = { Set-EpsonControl 'off' } }
    mute = @{ Usage = 'epson mute'; Description = 'Mute audio and video'; Run = { Set-EpsonControl 'mute' } }
    unmute = @{ Usage = 'epson unmute'; Description = 'Restore audio and video'; Run = { Set-EpsonControl 'unmute' } }
    input = @{ Usage = 'epson input'; Description = 'Choose a supported input'; Run = { Set-EpsonControl 'input' } }
    freeze = @{ Usage = 'epson freeze'; Description = 'Freeze the image on supported Epson Web API models'; Run = { Set-EpsonControl 'freeze' } }
    unfreeze = @{ Usage = 'epson unfreeze'; Description = 'Release image freeze'; Run = { Set-EpsonControl 'unfreeze' } }
    volume = @{ Usage = 'epson volume [up|down]'; Description = 'Adjust volume on supported Epson Web API models'; Run = { param($argument) Set-EpsonControl 'volume' $argument } }
    remote = @{ Usage = 'epson remote'; Description = 'Open the numbered remote menu'; Run = { Show-EpsonRemote } }
    disconnect = @{ Usage = 'epson disconnect'; Description = 'Clear the projector and session passwords'; Run = { Disconnect-Epson } }
}
$commands['epson'] = @{ Usage = 'epson help'; Description = 'PJLink and Epson projector controls'; Run = { param($argument) Invoke-Module $epsonCommands $argument } }
