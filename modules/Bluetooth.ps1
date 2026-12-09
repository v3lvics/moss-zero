function Initialize-MossBluetooth {
    if ($script:btAsTask) { return }
    Add-Type -AssemblyName System.Runtime.WindowsRuntime
    $null = [Windows.Devices.Bluetooth.BluetoothAdapter, Windows.Devices.Bluetooth, ContentType=WindowsRuntime]
    $null = [Windows.Devices.Enumeration.DeviceInformation, Windows.Devices.Enumeration, ContentType=WindowsRuntime]
    $script:btAsTask = [System.WindowsRuntimeSystemExtensions].GetMethods() |
        Where-Object { $_.Name -eq 'AsTask' -and $_.IsGenericMethodDefinition -and
            $_.GetParameters().Count -eq 2 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } |
        Select-Object -First 1
}
function ConvertTo-BluetoothTask($operation, [type]$resultType, $cancel) {
    ,$script:btAsTask.MakeGenericMethod($resultType).Invoke($null, @($operation, $cancel.Token))
}
function Wait-BluetoothTask($task, $cancel, [int]$seconds) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while (-not $task.IsCompleted) {
        if (Test-ScanCancelled) {
            $cancel.Cancel()
            throw 'Bluetooth operation cancelled.'
        }
        if ($clock.Elapsed.TotalSeconds -ge $seconds) {
            $cancel.Cancel()
            throw 'Windows Bluetooth enumeration timed out.'
        }
        Start-Sleep -Milliseconds 100
    }
    $task.GetAwaiter().GetResult()
}
function Get-MossBluetoothAdapter {
    Initialize-MossBluetooth
    $operation = [Windows.Devices.Bluetooth.BluetoothAdapter]::GetDefaultAsync()
    $cancel = New-Object Threading.CancellationTokenSource
    try {
        $task = ConvertTo-BluetoothTask $operation ([Windows.Devices.Bluetooth.BluetoothAdapter]) $cancel
        Wait-BluetoothTask $task $cancel 5
    }
    finally { $cancel.Dispose() }
}
function Show-BluetoothInfo {
    $adapter = Get-MossBluetoothAdapter
    if (-not $adapter) { throw 'Windows did not return a Bluetooth adapter.' }
    $radioOperation = $adapter.GetRadioAsync()
    $cancel = New-Object Threading.CancellationTokenSource
    try {
        $radioTask = ConvertTo-BluetoothTask $radioOperation ([Windows.Devices.Radios.Radio, Windows.System.Devices, ContentType=WindowsRuntime]) $cancel
        $radio = Wait-BluetoothTask $radioTask $cancel 5
    }
    finally { $cancel.Dispose() }
    Show-Table @([pscustomobject]@{
        Adapter = $radio.Name; State = $radio.State; Classic = $adapter.IsClassicSupported
        BLE = $adapter.IsLowEnergySupported; Address = '{0:X12}' -f $adapter.BluetoothAddress
    })
}
function Initialize-BluetoothWatcher {
    if ('MossZero.BluetoothWatch' -as [type]) { return }
    $framework = [Runtime.InteropServices.RuntimeEnvironment]::GetRuntimeDirectory()
    $metadata = Join-Path ([Environment]::SystemDirectory) 'WinMetadata'
    $compiler = New-Object Microsoft.CSharp.CSharpCodeProvider
    $options = New-Object CodeDom.Compiler.CompilerParameters
    $options.GenerateInMemory = $true
    $options.ReferencedAssemblies.AddRange([string[]]@(
        (Join-Path $framework 'System.Runtime.dll'),
        (Join-Path $framework 'System.Runtime.InteropServices.WindowsRuntime.dll'),
        (Join-Path $metadata 'Windows.Devices.winmd'),
        (Join-Path $metadata 'Windows.Foundation.winmd')
    ))
    try {
        $compiled = $compiler.CompileAssemblyFromFile($options, [string[]]@(Join-Path $moduleFolder 'BluetoothWatch.cs'))
        if ($compiled.Errors.HasErrors) { throw "Windows Bluetooth watcher could not load: $($compiled.Errors[0].ErrorText)" }
        $null = $compiled.CompiledAssembly
    }
    finally { $compiler.Dispose() }
}
function Find-MossBluetooth([switch]$Paired) {
    $adapter = Get-MossBluetoothAdapter
    if (-not $adapter) { throw 'Windows did not return a Bluetooth adapter.' }
    Initialize-BluetoothWatcher

    $selectors = [ordered]@{}
    if ($adapter.IsClassicSupported) { $selectors['Classic'] = '{e0cbf06c-cd8b-4647-bb8a-263b43f0f974}' }
    if ($adapter.IsLowEnergySupported) { $selectors['BLE'] = '{bb7bb05e-5972-42b5-94fc-76eaa7084d49}' }
    if (-not $selectors.Count) { throw 'The adapter reports no supported Bluetooth transports.' }

    [string[]]$properties = 'System.ItemNameDisplay', 'System.Devices.Aep.DeviceAddress',
        'System.Devices.Aep.IsConnected', 'System.Devices.Aep.IsPaired',
        'System.Devices.Aep.IsPresent', 'System.Devices.Aep.SignalStrength'
    $watchers = @()
    try {
        foreach ($transport in $selectors.Keys) {
            $query = 'System.Devices.Aep.ProtocolId:="{0}"' -f $selectors[$transport]
            if ($Paired) { $query = "($query) AND (System.Devices.Aep.IsPaired:=System.StructuredQueryType.Boolean#True)" }
            $watcher = [MossZero.BluetoothWatch]::new($query, $transport, $properties)
            $watchers += $watcher
            $watcher.Start()
        }
        $seconds = if ($Paired) { 5 } else { 12 }
        $clock = [Diagnostics.Stopwatch]::StartNew()
        while ($clock.Elapsed.TotalSeconds -lt $seconds) {
            if (Test-ScanCancelled) { throw 'Bluetooth discovery cancelled.' }
            Write-ScanProgress 'Bluetooth discovery' ($clock.Elapsed.TotalSeconds / $seconds)
            $states = @($watchers | ForEach-Object { $_.Status })
            if ($Paired -and 'Started' -notin $states) { break }
            Start-Sleep -Milliseconds 100
        }
        Write-ScanProgress 'Bluetooth discovery' 1
        foreach ($watcher in $watchers) {
            if ($watcher.Status -eq 'Aborted') { Write-Result 'A Bluetooth discovery provider stopped unexpectedly.' }
            foreach ($device in $watcher.Snapshot()) {
                if ($Paired -and -not $device.Paired) { continue }
                if (-not $Paired -and -not ($device.Present -or $device.Connected -or ($null -eq $device.Present -and $device.Signal -lt 0))) { continue }
                $device
            }
        }
    }
    finally {
        Complete-ScanProgress
        foreach ($watcher in $watchers) { $watcher.Dispose() }
    }
}
function Get-BluetoothCaption($device) {
    $name = if ($device.Name) { $device.Name } else { '(unnamed device)' }
    "$name  [$($device.Transport)]  $($device.Address)"
}
function Show-BluetoothDevices([switch]$Paired, [switch]$Overview) {
    if ((Test-InteractiveMoss) -and -not $Paired -and -not $Overview) {
        Show-LiveDiscovery 'Bluetooth'
        return
    }
    Write-Scan $(if ($Paired) { 'Reading paired Bluetooth devices.' } else { 'Discovering Classic and BLE devices.' })
    $script:btDevices = @()
    $script:btDevices = @(Find-MossBluetooth -Paired:$Paired | Sort-Object Name,Transport,Id -Unique)
    if ((Test-InteractiveMoss) -and -not $Overview -and $script:btDevices.Count) {
        $device = Select-Moss $script:btDevices 'Bluetooth devices' { param($item) Get-BluetoothCaption $item }
        if ($device) { Write-Result (($device | Format-List | Out-String).TrimEnd()) }
        return
    }
    Show-Table @(for ($i = 0; $i -lt $script:btDevices.Count; $i++) {
        $device = $script:btDevices[$i]
        $device | Select-Object @{n='Number';e={$i + 1}},Name,Transport,Address,Paired,Connected,Signal
    })
}
function Show-BluetoothDevice($number) {
    if (-not $script:btDevices.Count) { Show-BluetoothDevices -Paired -Overview }
    if (-not $script:btDevices.Count) { return }
    if ($number) {
        $index = 0
        if (-not [int]::TryParse($number, [ref]$index) -or $index -lt 1 -or $index -gt $script:btDevices.Count) {
            throw 'Use a device number from bt scan or bt list.'
        }
        $device = $script:btDevices[$index - 1]
    }
    else { $device = Select-Moss $script:btDevices 'Device number from the last Bluetooth list' { param($item) Get-BluetoothCaption $item } }
    if ($device) { Write-Result (($device | Format-List | Out-String).TrimEnd()) }
}
$btCommands = [ordered]@{
    scan = @{ Usage = 'bt scan'; Description = 'Discover nearby Bluetooth Classic and BLE devices'; Run = { Show-BluetoothDevices } }
    list = @{ Usage = 'bt list'; Description = 'Show paired Bluetooth devices'; Run = { Show-BluetoothDevices -Paired } }
    info = @{ Usage = 'bt info'; Description = 'Show the Bluetooth radio and supported transports'; Run = { Show-BluetoothInfo } }
    inspect = @{ Usage = 'bt inspect [number]'; Description = 'Show details for a device in the last list'; Run = { param($number) Show-BluetoothDevice $number } }
}
$commands['bt'] = @{ Usage = 'bt help'; Description = 'Bluetooth discovery and device information'; Run = { param($argument) Invoke-Module $btCommands $argument } }
