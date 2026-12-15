# Read-only boot/idle diagnostics. Changes nothing (winsat writes a temp file). Output: diag2.txt on the Desktop.
# Run as Administrator. Best run 20-30 min after boot, with nothing else open.
$ErrorActionPreference = 'Continue'
$out = Join-Path ([Environment]::GetFolderPath('Desktop')) 'diag2.txt'
$script:buf = New-Object System.Collections.Generic.List[string]
function Sec($title, [scriptblock]$code) {
    $script:buf.Add(""); $script:buf.Add("=== $title ===")
    try { $r = & $code | Out-String -Width 200; $script:buf.Add($r.TrimEnd()) }
    catch { $script:buf.Add("ERROR: $($_.Exception.Message)") }
}

Sec 'Uptime' {
    $os = Get-CimInstance Win32_OperatingSystem
    "Last boot: $($os.LastBootUpTime)  (uptime min: $([math]::Round(((Get-Date) - $os.LastBootUpTime).TotalMinutes)))"
    "Fast Startup (HiberbootEnabled): $((Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Power' -ErrorAction SilentlyContinue).HiberbootEnabled)"
}

Sec 'Idle load, 30s average' {
    $c = (Get-Counter '\Processor(_Total)\% Processor Time' -SampleInterval 2 -MaxSamples 15).CounterSamples.CookedValue
    $d = (Get-Counter '\PhysicalDisk(_Total)\% Disk Time' -SampleInterval 2 -MaxSamples 15).CounterSamples.CookedValue
    "CPU avg: $([math]::Round(($c | Measure-Object -Average).Average,1)) %   Disk busy avg: $([math]::Round(($d | Measure-Object -Average).Average,1)) %"
}

Sec 'Top processes by CPU (10s sample)' {
    $a = @{}; Get-Process | ForEach-Object { $a[$_.Id] = $_.CPU }
    Start-Sleep -Seconds 10
    Get-Process | ForEach-Object {
        $prev = $a[$_.Id]; if ($null -eq $prev) { $prev = 0 }
        [pscustomobject]@{ Name=$_.ProcessName; Id=$_.Id; CpuSec10s=[math]::Round(([double]$_.CPU - $prev),2) }
    } | Sort-Object CpuSec10s -Descending | Select-Object -First 10 | Format-Table -AutoSize
}

Sec 'Storage controller / mode (AHCI expected)' {
    Get-CimInstance Win32_IDEController | Select-Object Name, Service | Format-Table -AutoSize
    Get-CimInstance Win32_SCSIController | Select-Object Name, Service | Format-Table -AutoSize
}

Sec 'Disk speed (winsat, ~1 min). SATA3 SSD: ~450-550 MB/s seq read; ~250-290 = SATA2 link' {
    winsat disk -drive c -seq -read
    winsat disk -drive c -ran -read
}

Sec 'Boot performance events (Diagnostics-Performance)' {
    $ev = Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Diagnostics-Performance/Operational'; Id=100} -MaxEvents 3 -ErrorAction SilentlyContinue
    foreach ($e in $ev) {
        $x = [xml]$e.ToXml(); $h = @{}
        foreach ($d in $x.Event.EventData.Data) { $h[$d.Name] = $d.'#text' }
        "$($e.TimeCreated)  BootTime=$($h.BootTime) MainPath=$($h.MainPathBootTime) PostBoot=$($h.BootPostBootTime) Kernel/Init=$($h.BootKernelInitTime)"
    }
}

Sec 'What slowed the boot (events 101/102/103/106, last 10 each)' {
    foreach ($id in 101,102,103,106) {
        "-- Event $id"
        $ev = Get-WinEvent -FilterHashtable @{LogName='Microsoft-Windows-Diagnostics-Performance/Operational'; Id=$id} -MaxEvents 10 -ErrorAction SilentlyContinue
        foreach ($e in $ev) {
            $x = [xml]$e.ToXml(); $h = @{}
            foreach ($d in $x.Event.EventData.Data) { $h[$d.Name] = $d.'#text' }
            "$($e.TimeCreated)  $($h.FriendlyName) $($h.Name)  total=$($h.TotalTime) ms  degradation=$($h.DegradationTime) ms"
        }
    }
}

Sec 'Startup folders' {
    Get-ChildItem "$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup", "$env:ProgramData\Microsoft\Windows\Start Menu\Programs\StartUp" -Force -ErrorAction SilentlyContinue | Select-Object FullName
}

Sec 'Scheduled tasks, non-Microsoft, enabled' {
    Get-ScheduledTask | Where-Object { $_.TaskPath -notlike '\Microsoft\*' -and $_.State -ne 'Disabled' } | Select-Object TaskName, State, TaskPath | Format-Table -AutoSize
}

Sec 'Windows Update state' {
    "Reboot pending (WU): $(Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired')"
    "Reboot pending (CBS): $(Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending')"
    "SoftwareDistribution\Download MB: $([math]::Round((Get-ChildItem 'C:\Windows\SoftwareDistribution\Download' -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum/1MB))"
    Get-HotFix | Sort-Object InstalledOn -Descending | Select-Object -First 8 HotFixID, InstalledOn | Format-Table -AutoSize
}

Sec 'Service start state (services changed by tune.ps1)' {
    Get-Service TeamViewer, vrswrm-service, EldesService, WTabletServicePro, NvTelemetryContainer -ErrorAction SilentlyContinue | Select-Object Name, Status, StartType | Format-Table -AutoSize
}

$buf | Out-File -FilePath $out -Encoding utf8
Write-Host "Done. Result saved to: $out"
