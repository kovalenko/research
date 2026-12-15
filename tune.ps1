# Safe, reversible tuning for the XPS L702X.
#   .\tune.ps1                 apply: disable unneeded services/autostart (backup saved)
#   .\tune.ps1 -Clean          also clear Windows Update download cache and Temp folders
#   .\tune.ps1 -Undo           restore everything from the backup
# Run in PowerShell as Administrator. Nothing is uninstalled.
param([switch]$Undo, [switch]$Clean)

$ErrorActionPreference = 'Continue'
if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "Run as Administrator." -ForegroundColor Red; exit 1
}

$backup = Join-Path ([Environment]::GetFolderPath('Desktop')) 'tune-backup.json'
$svcNames = 'TeamViewer','vrswrm-service','EldesService','WTabletServicePro','NvTelemetryContainer'
$runRegex = 'OneDrive|Teams|TeamViewer|Wacom|Eldes|Swarm'
$runKeys  = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
            'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run',
            'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
$odPolicy = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\OneDrive'

function Set-SvcStart($name, $start, $delayed) {
    $mode = switch ($start) { 2 { if ($delayed -eq 1) { 'delayed-auto' } else { 'auto' } } 3 { 'demand' } 4 { 'disabled' } default { $null } }
    if ($mode) { sc.exe config $name start= $mode | Out-Null }
}

if ($Undo) {
    if (-not (Test-Path $backup)) { Write-Host "No backup at $backup" -ForegroundColor Red; exit 1 }
    $b = Get-Content $backup -Raw | ConvertFrom-Json
    foreach ($s in $b.services) {
        Set-SvcStart $s.Name $s.Start $s.Delayed
        if ($s.Start -eq 2) { Start-Service -Name $s.Name -ErrorAction SilentlyContinue }
        Write-Host "Restored service $($s.Name)"
    }
    foreach ($r in $b.runValues) {
        if (-not (Test-Path $r.Key)) { New-Item -Path $r.Key -Force | Out-Null }
        New-ItemProperty -Path $r.Key -Name $r.Name -Value $r.Value -PropertyType String -Force | Out-Null
        Write-Host "Restored autostart $($r.Name)"
    }
    if (-not $b.onedrivePolicyExisted) { Remove-ItemProperty -Path $odPolicy -Name DisableFileSyncNGSC -ErrorAction SilentlyContinue; Write-Host "OneDrive policy removed" }
    Write-Host "Undo done. Reboot recommended."
    exit 0
}

# Restore point (works only if System Protection is on; one per 24h by default)
try { Checkpoint-Computer -Description 'before tune.ps1' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop; Write-Host "Restore point created" }
catch { Write-Host "Restore point skipped: $($_.Exception.Message)" -ForegroundColor Yellow }

$b = [ordered]@{ services = @(); runValues = @(); onedrivePolicyExisted = $false }
if (Test-Path $backup) {
    $old = Get-Content $backup -Raw | ConvertFrom-Json
    $b.services = @($old.services); $b.runValues = @($old.runValues); $b.onedrivePolicyExisted = [bool]$old.onedrivePolicyExisted
}

# 1. Services -> Disabled + stopped
foreach ($n in $svcNames) {
    $reg = "HKLM:\SYSTEM\CurrentControlSet\Services\$n"
    if (-not (Test-Path $reg)) { Write-Host "Service $n not found, skipped"; continue }
    $p = Get-ItemProperty $reg
    if ($p.Start -ne 4 -and -not ($b.services | Where-Object Name -eq $n)) {
        $b.services += [pscustomobject]@{ Name = $n; Start = [int]$p.Start; Delayed = [int]$p.DelayedAutostart }
    }
    sc.exe config $n start= disabled | Out-Null
    Stop-Service -Name $n -Force -ErrorAction SilentlyContinue
    Write-Host "Disabled service $n"
}

# 2. Autostart values (Run keys) for the apps you do not use
foreach ($k in $runKeys) {
    if (-not (Test-Path $k)) { continue }
    $props = Get-ItemProperty $k
    foreach ($pr in $props.PSObject.Properties) {
        if ($pr.Name -like 'PS*') { continue }
        if ($pr.Name -match $runRegex -or "$($pr.Value)" -match $runRegex) {
            $b.runValues += [pscustomobject]@{ Key = $k; Name = $pr.Name; Value = "$($pr.Value)" }
            Remove-ItemProperty -Path $k -Name $pr.Name
            Write-Host "Removed autostart $($pr.Name) from $k"
        }
    }
}

# 3. OneDrive: disable via policy (works whatever starts it) and close it
if (Test-Path $odPolicy) { $b.onedrivePolicyExisted = $null -ne (Get-ItemProperty $odPolicy -Name DisableFileSyncNGSC -ErrorAction SilentlyContinue) }
if (-not (Test-Path $odPolicy)) { New-Item -Path $odPolicy -Force | Out-Null }
New-ItemProperty -Path $odPolicy -Name DisableFileSyncNGSC -Value 1 -PropertyType DWord -Force | Out-Null
Get-Process OneDrive -ErrorAction SilentlyContinue | Stop-Process -Force
Write-Host "OneDrive disabled by policy (files in the OneDrive folder are NOT deleted)"

# 4. Close Teams / Wacom / TeamViewer user processes now
Get-Process Teams, TeamViewer, TeamViewer_Desktop, WacomHost, Wacom_TabletUser -ErrorAction SilentlyContinue | Stop-Process -Force

# 5. Optional cleanup
if ($Clean) {
    Write-Host "Cleaning update cache and Temp..."
    Stop-Service wuauserv, bits -Force -ErrorAction SilentlyContinue
    Get-ChildItem 'C:\Windows\SoftwareDistribution\Download' -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    Get-ChildItem 'C:\Windows\Temp' -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    Get-ChildItem $env:TEMP -Force -ErrorAction SilentlyContinue | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
    Start-Service wuauserv, bits -ErrorAction SilentlyContinue
    Write-Host "Cleanup done (files in use were skipped)"
}

$b | ConvertTo-Json -Depth 4 | Out-File $backup -Encoding utf8
Write-Host ""
Write-Host "Done. Backup: $backup  (undo: .\tune.ps1 -Undo). Reboot now."
