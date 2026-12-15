# 1) Removes Dropbox from autostart (Run keys), 2) sets "Autodesk Content Service" to manual start.
#   .\tune3.ps1          apply (backup: tune3-backup.json on the Desktop)
#   .\tune3.ps1 -Undo    restore
# Run in PowerShell as Administrator. Nothing is uninstalled; running processes are not killed.
param([switch]$Undo)

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "Run as Administrator." -ForegroundColor Red; exit 1
}

$backup  = Join-Path ([Environment]::GetFolderPath('Desktop')) 'tune3-backup.json'
$svcName = 'Autodesk Content Service'
$runKeys = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
           'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce',
           'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run',
           'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'

function Set-SvcStart($name, $start, $delayed) {
    $mode = switch ($start) { 2 { if ($delayed -eq 1) { 'delayed-auto' } else { 'auto' } } 3 { 'demand' } 4 { 'disabled' } default { $null } }
    if ($mode) { sc.exe config $name start= $mode | Out-Null }
}

if ($Undo) {
    if (-not (Test-Path $backup)) { Write-Host "No backup at $backup" -ForegroundColor Red; exit 1 }
    $b = Get-Content $backup -Raw | ConvertFrom-Json
    foreach ($s in @($b.services)) { Set-SvcStart $s.Name $s.Start $s.Delayed; Write-Host "Restored service $($s.Name)" }
    foreach ($r in @($b.runValues)) {
        if (-not (Test-Path $r.Key)) { New-Item -Path $r.Key -Force | Out-Null }
        New-ItemProperty -Path $r.Key -Name $r.Name -Value $r.Value -PropertyType String -Force | Out-Null
        Write-Host "Restored autostart $($r.Name)"
    }
    exit 0
}

$b = [ordered]@{ services = @(); runValues = @() }
if (Test-Path $backup) { $old = Get-Content $backup -Raw | ConvertFrom-Json; $b.services = @($old.services); $b.runValues = @($old.runValues) }

# Dropbox autostart
$found = $false
foreach ($k in $runKeys) {
    if (-not (Test-Path $k)) { continue }
    foreach ($pr in (Get-ItemProperty $k).PSObject.Properties) {
        if ($pr.Name -like 'PS*') { continue }
        if ($pr.Name -match 'Dropbox' -or "$($pr.Value)" -match 'Dropbox') {
            $b.runValues += [pscustomobject]@{ Key = $k; Name = $pr.Name; Value = "$($pr.Value)" }
            Remove-ItemProperty -Path $k -Name $pr.Name
            Write-Host "Removed Dropbox autostart '$($pr.Name)' from $k"
            $found = $true
        }
    }
}
if (-not $found) {
    Write-Host "No Dropbox entry in Run keys. Dropbox probably starts from its own setting." -ForegroundColor Yellow
}
Write-Host "NOTE: also untick Dropbox tray icon > Preferences > General > 'Start Dropbox on system startup'," -ForegroundColor Yellow
Write-Host "      otherwise Dropbox can re-create its autostart entry after an update." -ForegroundColor Yellow

# Autodesk Content Service -> manual
$svc = Get-Service -Name $svcName -ErrorAction SilentlyContinue
if ($svc) {
    $p = Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\$svcName"
    if ($p.Start -ne 3 -and -not (@($b.services) | Where-Object Name -eq $svcName)) {
        $b.services += [pscustomobject]@{ Name = $svcName; Start = [int]$p.Start; Delayed = [int]$p.DelayedAutostart }
    }
    sc.exe config $svcName start= demand | Out-Null
    Stop-Service -Name $svcName -Force -ErrorAction SilentlyContinue
    Write-Host "Service '$svcName' set to manual and stopped"
} else {
    Write-Host "Service '$svcName' not found" -ForegroundColor Yellow
}

ConvertTo-Json -InputObject $b -Depth 4 | Out-File $backup -Encoding utf8
Write-Host "Done. Backup: $backup  (undo: .\tune3.ps1 -Undo). Running Dropbox keeps running until reboot."
