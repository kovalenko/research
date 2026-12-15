# Disables a fixed set of scheduled tasks (reversible). Nothing is deleted.
#   .\tune2.ps1          disable the tasks, save the list to tune2-backup.json
#   .\tune2.ps1 -Undo    enable exactly the tasks that this script disabled
# Run in PowerShell as Administrator.
param([switch]$Undo)

if (-not ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "Run as Administrator." -ForegroundColor Red; exit 1
}

$backup = Join-Path ([Environment]::GetFolderPath('Desktop')) 'tune2-backup.json'
# Name patterns (-like). Only tasks outside \Microsoft\ are touched.
$patterns = 'OneDrive*', 'NvTmMon_*', 'NvTmRep_*', 'NvProfileUpdater*', 'Adobe Acrobat Update Task'

if ($Undo) {
    if (-not (Test-Path $backup)) { Write-Host "No backup at $backup" -ForegroundColor Red; exit 1 }
    foreach ($t in @(Get-Content $backup -Raw | ConvertFrom-Json)) {
        Enable-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -ErrorAction SilentlyContinue | Out-Null
        Write-Host "Enabled: $($t.TaskName)"
    }
    exit 0
}

$done = @()
if (Test-Path $backup) { $done = @(Get-Content $backup -Raw | ConvertFrom-Json) }

$tasks = Get-ScheduledTask | Where-Object {
    $n = $_.TaskName
    $_.TaskPath -notlike '\Microsoft\*' -and $_.State -ne 'Disabled' -and ($patterns | Where-Object { $n -like $_ })
}
foreach ($t in $tasks) {
    $done += [pscustomobject]@{ TaskName = $t.TaskName; TaskPath = $t.TaskPath }
    Disable-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath | Out-Null
    Write-Host "Disabled: $($t.TaskName)"
}
if (-not $tasks) { Write-Host "Nothing to disable (already done or tasks not found)." }

ConvertTo-Json -InputObject @($done) | Out-File $backup -Encoding utf8
Write-Host "Backup: $backup  (undo: .\tune2.ps1 -Undo)"
