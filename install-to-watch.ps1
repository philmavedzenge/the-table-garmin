# Copies the built app to a USB-connected Garmin watch (MTP) into GARMIN\Apps.
# Usage: powershell -File install-to-watch.ps1 [-WaitSeconds 600]
param([int]$WaitSeconds = 0)

$prg = Join-Path $PSScriptRoot "watch\bin\TheTable.prg"
if (-not (Test-Path $prg)) { Write-Output "Build first: $prg not found"; exit 1 }

$shell = New-Object -ComObject Shell.Application
$deadline = (Get-Date).AddSeconds($WaitSeconds)
do {
    $watch = $shell.NameSpace(17).Items() | Where-Object { $_.Name -match "Forerunner|Garmin" } | Select-Object -First 1
    if ($watch) { break }
    Start-Sleep -Seconds 3
} while ((Get-Date) -lt $deadline)
if (-not $watch) { Write-Output "Watch not found. Plug it in by USB and unlock it."; exit 1 }
Write-Output "Found $($watch.Name)"

# Watch root -> internal storage -> GARMIN -> Apps
function Get-Child($folder, $pattern) {
    $folder.GetFolder.Items() | Where-Object { $_.Name -match $pattern } | Select-Object -First 1
}
$storage = $watch.GetFolder.Items() | Select-Object -First 1
$garmin = Get-Child $storage "^GARMIN$"
if (-not $garmin) { Write-Output "GARMIN folder not found on the watch"; exit 1 }
$apps = Get-Child $garmin "^Apps$"
if (-not $apps) { Write-Output "GARMIN\Apps folder not found on the watch"; exit 1 }

$apps.GetFolder.CopyHere($prg, 0x14)  # 0x10 yes-to-all, 0x04 no progress dialog
for ($i = 0; $i -lt 40; $i++) {
    Start-Sleep -Milliseconds 500
    if ($apps.GetFolder.Items() | Where-Object { $_.Name -match "^TheTable" }) {
        Write-Output "Installed TheTable.prg on $($watch.Name). Unplug the watch to finish."
        exit 0
    }
}
Write-Output "Copy did not show up on the watch; check GARMIN\Apps manually."
exit 1
