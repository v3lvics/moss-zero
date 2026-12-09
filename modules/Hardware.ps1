function Show-UsbDevices([switch]$Overview) {
    if ((Test-InteractiveMoss) -and -not $Overview) {
        try {
            $devices = @(Get-PnpDevice -PresentOnly | Where-Object { $_.InstanceId -like 'USB\*' } |
                Sort-Object FriendlyName, InstanceId)
        }
        catch { $devices = @() }
        if ($devices.Count) {
            $device = Select-Moss $devices 'Connected USB devices' {
                param($item)
                if ($item.FriendlyName) { "$($item.FriendlyName)  [$($item.Status)]" } else { $item.InstanceId }
            }
            if ($device) { Write-Result (($device | Format-List FriendlyName,Class,Status,Manufacturer,InstanceId | Out-String).TrimEnd()) }
            return
        }
    }
    Invoke-MossNative 'pnputil.exe' '/enum-devices /connected /bus USB'
}
function Show-SystemInfo {
    try {
        $pc = Get-CimInstance Win32_ComputerSystem -OperationTimeoutSec 5
        $os = Get-CimInstance Win32_OperatingSystem -OperationTimeoutSec 5
        $cpu = Get-CimInstance Win32_Processor -OperationTimeoutSec 5
        Write-Result (([pscustomobject]@{
            Computer = $env:COMPUTERNAME; Model = "$($pc.Manufacturer) $($pc.Model)"
            Windows = "$($os.Caption) (build $($os.BuildNumber))"
            Processor = $cpu.Name -join ', '; LogicalProcessors = $pc.NumberOfLogicalProcessors
            MemoryGB = [Math]::Round($pc.TotalPhysicalMemory / 1GB, 1)
            Architecture = $os.OSArchitecture
        } | Format-List | Out-String).TrimEnd())
    }
    catch {
        Write-Result "Windows hardware inventory is unavailable: $($_.Exception.Message)"
        Write-Result "Computer: $env:COMPUTERNAME"
        Write-Result "Windows: $([Environment]::OSVersion.Version)"
        Write-Result "Architecture: $env:PROCESSOR_ARCHITECTURE"
        Write-Result "CPU: $env:PROCESSOR_IDENTIFIER ($([Environment]::ProcessorCount) logical processors)"
    }
}
function Invoke-MossSections($sections) {
    foreach ($section in $sections.GetEnumerator()) {
        Write-Section $section.Key
        if ($script:scanCancelled) { break }
        try { & $section.Value }
        catch {
            Write-Host $_.Exception.Message -ForegroundColor Yellow
            if ($_.Exception.Message -like '*cancelled*') { break }
        }
    }
}
$usbCommands = [ordered]@{
    list = @{ Usage = 'usb list'; Description = 'List connected USB devices'; Run = { Show-UsbDevices } }
}
$sysCommands = [ordered]@{
    info = @{ Usage = 'sys info'; Description = 'Show PC specifications'; Run = { Show-SystemInfo } }
}
$scanCommands = [ordered]@{
    all = @{ Usage = 'scan all'; Description = 'Run Wi-Fi, Bluetooth, USB and local network discovery'; Run = {
        if (Test-InteractiveMoss) {
            $network = Select-LiveSubnet 'Select an authorized network, or Esc to scan local hardware only'
            $sources = @('Wi-Fi', 'Bluetooth', 'USB')
            if ($network) { $sources += 'Network' }
            Show-LiveDiscovery $sources $network
            return
        }
        $script:scanCancelled = $false
        Invoke-MossSections ([ordered]@{
            'Wi-Fi' = { Show-WifiScan -Overview }
            Bluetooth = { Show-BluetoothDevices -Overview }
            USB = { Show-UsbDevices -Overview }
            'Local network' = { Show-NetScan -Overview }
        })
    } }
}
$commands['usb'] = @{ Usage = 'usb help'; Description = 'USB device inventory'; Run = { param($argument) Invoke-Module $usbCommands $argument } }
$commands['sys'] = @{ Usage = 'sys help'; Description = 'PC specifications'; Run = { param($argument) Invoke-Module $sysCommands $argument } }
$commands['scan'] = @{ Usage = 'scan all'; Description = 'Combined discovery'; Run = { param($argument) Invoke-Module $scanCommands $argument } }
$commands['hardware'] = @{ Usage = 'hardware'; Description = 'Show detected hardware and module availability'; Run = {
    $script:scanCancelled = $false
    Invoke-MossSections ([ordered]@{
        'PC' = { Show-SystemInfo }
        'Wi-Fi adapter' = { Invoke-MossNative 'netsh.exe' 'wlan show drivers' }
        'Bluetooth adapter' = { Show-BluetoothInfo }
        'USB' = { Show-UsbDevices -Overview }
        'Active IPv4 adapters' = { Show-Table @(Get-MossSubnet | Select-Object Adapter,LocalAddress,Gateway) }
        'Projector control' = { Write-Result 'Requires a networked Epson projector. Type epson help.' }
    })
} }
