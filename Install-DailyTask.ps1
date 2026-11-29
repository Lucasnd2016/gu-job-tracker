<#
  Install-DailyTask.ps1
  Sets up (or updates) the Windows scheduled task that refreshes the tracker every morning.
  Run it once on whichever computer will own the tracker, from inside the tracker folder.
  It always points the task at the folder this script is in, so run it again after moving the folder.

  Examples:
    powershell -ExecutionPolicy Bypass -File .\Install-DailyTask.ps1                       # 8:00 AM and 5:00 PM, 25-minute limit
    powershell -ExecutionPolicy Bypass -File .\Install-DailyTask.ps1 -At 7:30am,12:00pm,5:00pm
    powershell -ExecutionPolicy Bypass -File .\Install-DailyTask.ps1 -At 8:00am -LimitMinutes 30   # once a day
    powershell -ExecutionPolicy Bypass -File .\Install-DailyTask.ps1 -Remove               # turn the automatic updates off
#>
param(
  [string[]]$At = @('8:00am', '5:00pm'),
  [int]$LimitMinutes = 25,
  [string]$TaskName = 'NatSec Job Tracker',
  [switch]$Remove
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path

if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
  Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
  if ($Remove) { Write-Host "Removed the '$TaskName' daily refresh."; return }
} elseif ($Remove) { Write-Host "There was no '$TaskName' task to remove."; return }

$arg = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$root\Run-Daily.ps1`" -LimitMinutes $LimitMinutes"
$action   = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arg -WorkingDirectory $root
$trigger  = @($At | ForEach-Object { New-ScheduledTaskTrigger -Daily -At $_ })
# -WakeToRun: wake the computer from sleep at the scheduled time. Windows only honors this if
#             "Allow wake timers" is enabled in Power Options (Sleep), for plugged-in and battery separately.
# -StartWhenAvailable: if the computer was off or asleep at the scheduled time, run as soon as it can.
# No "only if network" condition: Run-Daily.ps1 waits up to 10 minutes for the internet after waking
#   (and keeps the computer awake while it works) instead of letting Windows skip the run.
# Windows' own cut-off sits 15 minutes above the tracker's limit (10 min internet wait + upload),
#   so Run-Daily always gets to finish or alert first.
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -WakeToRun -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
              -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes ($LimitMinutes + 15))
Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings `
  -Description "Updates the Georgetown National Security Tech Job Tracker in $root at $($At -join ' and ') ($LimitMinutes-minute limit with alert)" | Out-Null

$next = (Get-ScheduledTaskInfo -TaskName $TaskName).NextRunTime
Write-Host "Automatic updates set: every day at $($At -join ' and '), $LimitMinutes-minute limit, folder $root"
$wake = powercfg /query SCHEME_CURRENT SUB_SLEEP RTCWAKE | Select-String 'Current (AC|DC) Power Setting Index: 0x0+(\d)' | ForEach-Object { $_.Matches[0].Groups[2].Value }
if ($wake -and ($wake -contains '0')) { Write-Host "Note: 'Allow wake timers' is off for battery and/or plugged-in power, so Windows may not wake the computer for updates. Turn it on in Power Options > Change advanced power settings > Sleep > Allow wake timers." }
Write-Host "Next run: $next"
