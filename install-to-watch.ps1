# Copies the built app to a USB-connected Garmin watch (MTP) into GARMIN\Apps.
# Usage: powershell -File install-to-watch.ps1 [-WaitSeconds 600] [-DeviceName "Forerunner 970"]
param(
    [int]$WaitSeconds = 0,
    [string]$DeviceName = "Forerunner 970"
)

$prg = Join-Path $PSScriptRoot "watch\bin\TheTable.prg"
if (-not (Test-Path $prg)) { Write-Output "Build first: $prg not found"; exit 1 }
$prgName = Split-Path $prg -Leaf
$prgSize = (Get-Item $prg).Length

$shell = New-Object -ComObject Shell.Application
$deadline = (Get-Date).AddSeconds($WaitSeconds)
do {
    $watch = $shell.NameSpace(17).Items() | Where-Object { $_.Name -like "*$DeviceName*" } | Select-Object -First 1
    if ($watch) { break }
    Start-Sleep -Seconds 3
} while ((Get-Date) -lt $deadline)
if (-not $watch) { Write-Output "$DeviceName not found. Plug it in by USB and unlock it."; exit 1 }

function Get-Child($folder, $pattern) {
    $folder.GetFolder.Items() | Where-Object { $_.Name -match $pattern } | Select-Object -First 1
}
function Get-Installed($appsFolder) {
    $appsFolder.GetFolder.Items() | Where-Object { $_.Name -eq $prgName -or $_.Name -eq "TheTable" } | Select-Object -First 1
}

# Watch root -> internal storage -> GARMIN -> Apps
$storage = $watch.GetFolder.Items() | Select-Object -First 1
$garmin = Get-Child $storage "^GARMIN$"
if (-not $garmin) { Write-Output "GARMIN folder not found on $($watch.Name)"; exit 1 }
$apps = Get-Child $garmin "^Apps$"
if (-not $apps) { Write-Output "GARMIN\Apps folder not found on $($watch.Name)"; exit 1 }
Write-Output "Installing to $($watch.Name)\$($storage.Name)\GARMIN\Apps"

# Remember any previous copy so an old file isn't mistaken for the new one.
$old = Get-Installed $apps
# MTP items report Size/ModifyDate as 0; the System.* properties are real.
$oldDate = if ($old) { $old.ExtendedProperty("System.DateModified") } else { $null }

$apps.GetFolder.CopyHere($prg, 0x14)  # 0x10 yes-to-all (overwrite), 0x04 no progress dialog

# CopyHere returns before the transfer ends: wait until the file on the watch
# has the full size and (if there was an old copy) a different date.
for ($i = 0; $i -lt 120; $i++) {
    Start-Sleep -Milliseconds 500
    $new = Get-Installed $apps
    if ($new -and [long]$new.ExtendedProperty("System.Size") -eq $prgSize -and
        ($null -eq $oldDate -or $new.ExtendedProperty("System.DateModified") -ne $oldDate)) {
        Start-Sleep -Seconds 2  # let the device finish writing
        Write-Output "Installed $prgName ($prgSize bytes) on $($watch.Name). You can unplug the watch now."
        exit 0
    }
}
Write-Output "Couldn't confirm the copy finished. Don't unplug yet; check GARMIN\Apps for $prgName ($prgSize bytes)."
exit 1
