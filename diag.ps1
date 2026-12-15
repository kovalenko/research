# Read-only diagnostics. Changes nothing. Output: diag.txt on the Desktop.
# Run in PowerShell (preferably as Administrator, for SMART and temperatures).
$ErrorActionPreference = 'Continue'
$out = Join-Path ([Environment]::GetFolderPath('Desktop')) 'diag.txt'
$script:buf = New-Object System.Collections.Generic.List[string]

function Sec($title, [scriptblock]$code) {
    $script:buf.Add("")
    $script:buf.Add("=== $title ===")
    try { $r = & $code | Out-String -Width 200; $script:buf.Add($r.TrimEnd()) }
    catch { $script:buf.Add("ERROR: $($_.Exception.Message)") }
}

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$buf.Add("Admin: $isAdmin   Date: $(Get-Date -Format s)")

Sec 'System' {
    $cs = Get-CimInstance Win32_ComputerSystem
    $os = Get-CimInstance Win32_OperatingSystem
    $bios = Get-CimInstance Win32_BIOS
    "Model: $($cs.Manufacturer) $($cs.Model)"
    "BIOS: $($bios.SMBIOSBIOSVersion) ($($bios.ReleaseDate))"
    "OS: $($os.Caption) build $($os.BuildNumber) $($os.OSArchitecture)"
    "Installed: $($os.InstallDate)"
    "Last boot: $($os.LastBootUpTime)  (uptime days: $([math]::Round(((Get-Date) - $os.LastBootUpTime).TotalDays,1)))"
}

Sec 'CPU' {
    Get-CimInstance Win32_Processor | Select-Object Name, NumberOfCores, NumberOfLogicalProcessors, MaxClockSpeed, CurrentClockSpeed | Format-List
    $c = (Get-Counter '\Processor(_Total)\% Processor Time' -SampleInterval 1 -MaxSamples 5).CounterSamples.CookedValue
    "Avg CPU load over 5s: $([math]::Round(($c | Measure-Object -Average).Average,1)) %"
}

Sec 'RAM' {
    $os = Get-CimInstance Win32_OperatingSystem
    "Total: $([math]::Round($os.TotalVisibleMemorySize/1MB,2)) GB, free: $([math]::Round($os.FreePhysicalMemory/1MB,2)) GB"
    $arr = Get-CimInstance Win32_PhysicalMemoryArray
    "Slots total: $(($arr | Measure-Object MemoryDevices -Sum).Sum), max supported GB: $([math]::Round(($arr | Measure-Object MaxCapacity -Sum).Sum/1MB,0))"
    $types = @{20='DDR';21='DDR2';24='DDR3';26='DDR4';34='DDR5'}
    Get-CimInstance Win32_PhysicalMemory | ForEach-Object {
        $t = $types[[int]$_.SMBIOSMemoryType]; if (-not $t) { $t = "type$($_.SMBIOSMemoryType)" }
        "  Slot $($_.DeviceLocator): $([math]::Round($_.Capacity/1GB,0)) GB $t $($_.Speed) MHz $($_.PartNumber)"
    }
    $pf = Get-CimInstance Win32_PageFileUsage
    "Pagefile: $(($pf | ForEach-Object { "$($_.Name) used $($_.CurrentUsage) MB of $($_.AllocatedBaseSize) MB" }) -join '; ')"
}

Sec 'Disks' {
    Get-PhysicalDisk | Select-Object FriendlyName, MediaType, BusType, SpindleSpeed, HealthStatus, OperationalStatus, @{n='SizeGB';e={[math]::Round($_.Size/1GB)}} | Format-Table -AutoSize
    Get-PhysicalDisk | Get-StorageReliabilityCounter | Select-Object DeviceId, Temperature, Wear, PowerOnHours, ReadErrorsTotal, WriteErrorsTotal | Format-Table -AutoSize
    Get-Volume | Where-Object DriveLetter | Select-Object DriveLetter, FileSystemLabel, @{n='SizeGB';e={[math]::Round($_.Size/1GB)}}, @{n='FreeGB';e={[math]::Round($_.SizeRemaining/1GB,1)}} | Format-Table -AutoSize
    $q = (Get-Counter '\PhysicalDisk(_Total)\% Disk Time' -SampleInterval 1 -MaxSamples 5).CounterSamples.CookedValue
    "Avg disk busy over 5s: $([math]::Round(($q | Measure-Object -Average).Average,1)) %"
}

Sec 'Top processes by CPU (5s sample)' {
    $a = @{}; Get-Process | ForEach-Object { $a[$_.Id] = $_.CPU }
    Start-Sleep -Seconds 5
    Get-Process | ForEach-Object {
        $prev = $a[$_.Id]; if ($null -eq $prev) { $prev = 0 }
        [pscustomobject]@{ Name=$_.ProcessName; Id=$_.Id; CpuSec5s=[math]::Round(([double]$_.CPU - $prev),2) }
    } | Sort-Object CpuSec5s -Descending | Select-Object -First 12 | Format-Table -AutoSize
}

Sec 'Top processes by RAM' {
    Get-Process | Group-Object ProcessName | ForEach-Object {
        [pscustomobject]@{ Name=$_.Name; Count=$_.Count; MB=[math]::Round(($_.Group | Measure-Object WorkingSet64 -Sum).Sum/1MB) }
    } | Sort-Object MB -Descending | Select-Object -First 15 | Format-Table -AutoSize
}

Sec 'Startup commands' {
    Get-CimInstance Win32_StartupCommand | Select-Object Name, Command, Location | Format-Table -AutoSize -Wrap
}

Sec 'Startup via Run keys (HKLM + HKCU)' {
    foreach ($p in 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run','HKCU:\Software\Microsoft\Windows\CurrentVersion\Run') {
        Get-ItemProperty $p -ErrorAction SilentlyContinue | Select-Object * -ExcludeProperty PS* | Format-List
    }
}

Sec 'Auto-start services that are not Microsoft (approx.)' {
    Get-CimInstance Win32_Service | Where-Object { $_.StartMode -eq 'Auto' -and $_.PathName -notmatch 'Windows|system32' } | Select-Object Name, State, PathName | Format-Table -AutoSize -Wrap
}

Sec 'Antivirus' {
    Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct | Select-Object displayName, productState | Format-Table -AutoSize
}

Sec 'Installed programs' {
    $keys = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    Get-ItemProperty $keys -ErrorAction SilentlyContinue | Where-Object DisplayName | Sort-Object DisplayName | Select-Object DisplayName, DisplayVersion, Publisher | Format-Table -AutoSize
}

Sec 'Power plan' { powercfg /getactivescheme }

Sec 'Boot duration (last boots, ms)' {
    Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Diagnostics-Performance/Operational'; Id=100} -MaxEvents 5 |
      ForEach-Object { $x = [xml]$_.ToXml(); "$($_.TimeCreated)  BootTime=$(($x.Event.EventData.Data | Where-Object Name -eq 'BootTime').'#text')" }
}

Sec 'Disk/NTFS errors in System log, last 30 days' {
    $e = Get-WinEvent -FilterHashtable @{LogName='System'; ProviderName='disk','Ntfs','storahci','stornvme'; Level=1,2,3; StartTime=(Get-Date).AddDays(-30)} -ErrorAction SilentlyContinue
    "Count: $(@($e).Count)"
    $e | Select-Object -First 8 | ForEach-Object { "$($_.TimeCreated) [$($_.ProviderName)] id=$($_.Id) $(($_.Message -split "`n")[0])" }
}

Sec 'Temperature (ACPI, may be unavailable)' {
    Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature | ForEach-Object { "$($_.InstanceName): $([math]::Round($_.CurrentTemperature/10 - 273.15,1)) C" }
}

Sec 'Battery' {
    Get-CimInstance Win32_Battery | Select-Object Status, EstimatedChargeRemaining | Format-List
    $d = Get-CimInstance -Namespace root/wmi -ClassName BatteryStaticData -ErrorAction SilentlyContinue
    $f = Get-CimInstance -Namespace root/wmi -ClassName BatteryFullChargedCapacity -ErrorAction SilentlyContinue
    if ($d -and $f) { "Design capacity: $($d.DesignedCapacity) mWh, full charge now: $($f.FullChargedCapacity) mWh" }
}

Sec 'Junk size (MB)' {
    foreach ($p in $env:TEMP, 'C:\Windows\Temp', 'C:\Windows\SoftwareDistribution\Download', 'C:\Windows.old') {
        if (Test-Path $p) { "$p : $([math]::Round((Get-ChildItem $p -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum/1MB)) MB" }
    }
}

$buf | Out-File -FilePath $out -Encoding utf8
Write-Host "Done. Result saved to: $out"
Write-Host "Skim it before sending (it lists installed programs and PC model, no passwords or serial numbers)."
