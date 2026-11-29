<#
  Run-Daily.ps1  (what the scheduled task runs, at 8 AM and 5 PM)
  Runs Update-Jobs.ps1 with a time limit. If the refresh runs longer than the limit it is stopped,
  and you get a Windows notification plus a warning banner on the dashboard. Same if it fails.
  Every run is recorded in data\run-status.js (shown on the dashboard) and data\run-history.csv.

  So it works when the laptop was asleep:
    - it tells Windows to stay awake until the update and upload are done (otherwise a laptop woken
      by the task can drop back to sleep after ~2 minutes without keyboard/mouse activity), and
    - it waits up to 10 minutes for an internet connection after waking instead of giving up.
#>
param([double]$LimitMinutes = 25)

$ErrorActionPreference = 'Stop'
$root    = Split-Path -Parent $MyInvocation.MyCommand.Path
# Since Nov 29, 2026 GitHub runs the updates (.github\workflows\update-jobs.yml), so this computer doesn't need to.
if (Test-Path (Join-Path $root '.github\workflows\update-jobs.yml')) { Write-Host 'Updates now run on GitHub; nothing to do here.'; exit 0 }
$dataDir = Join-Path $root 'data'
if (-not (Test-Path $dataDir)) { New-Item -ItemType Directory $dataDir | Out-Null }
$log     = Join-Path $dataDir 'last-run.log'
$errLog  = Join-Path $dataDir 'last-run-errors.log'
$utf8    = New-Object System.Text.UTF8Encoding($false)

function Show-Alert($title, $body) {
  # Windows notification (built into Windows 10/11, no extra software)
  try {
    [Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
    [Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
    $esc = { param($s) [Security.SecurityElement]::Escape($s) }
    $xml = New-Object Windows.Data.Xml.Dom.XmlDocument
    $xml.LoadXml("<toast scenario='reminder'><visual><binding template='ToastGeneric'><text>$(& $esc $title)</text><text>$(& $esc $body)</text></binding></visual><actions><action content='OK' arguments='dismiss' activationType='system'/></actions></toast>")
    $appId = '{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe'
    [Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier($appId).Show([Windows.UI.Notifications.ToastNotification]::new($xml))
  } catch {
    # fallback: a plain pop-up that closes itself after 10 minutes
    try { (New-Object -ComObject WScript.Shell).Popup($body, 600, $title, 0x30) | Out-Null } catch { }
  }
}

# --- stay awake until finished (released automatically when this script exits) ---
try {
  Add-Type -Namespace GUJobTracker -Name Power -MemberDefinition '[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint esFlags);' -ErrorAction Stop
  # ES_CONTINUOUS | ES_SYSTEM_REQUIRED = 0x80000001 (written in decimal: PowerShell 5.1 reads that hex as a negative number)
  if ([GUJobTracker.Power]::SetThreadExecutionState([uint32]2147483649) -eq 0) { Write-Warning 'Could not ask Windows to stay awake' }
} catch { }

# --- after waking, Wi-Fi can take a moment: wait up to 10 minutes for the internet ---
$netDeadline = (Get-Date).AddMinutes(10); $online = $false
while (-not $online -and (Get-Date) -lt $netDeadline) {
  try { $null = Invoke-WebRequest -UseBasicParsing 'https://api.github.com' -Method Head -TimeoutSec 15; $online = $true }
  catch { if ($_.Exception.Response) { $online = $true } else { Start-Sleep -Seconds 20 } }   # any reply at all = online
}
if (-not $online) {
  $rec = [ordered]@{ at = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss'); minutes = 10; limit = $LimitMinutes; status = 'failed'; detail = 'No internet connection after waking' }
  $hist = Join-Path $dataDir 'run-history.csv'
  if (-not (Test-Path $hist)) { [IO.File]::WriteAllText($hist, "started,minutes,limit,status,detail`r`n", $utf8) }
  [IO.File]::AppendAllText($hist, ('{0},{1},{2},{3},"{4}"' -f $rec.at, 10, $LimitMinutes, 'failed', $rec.detail) + "`r`n", $utf8)
  Show-Alert 'Job tracker skipped an update' "There was no internet connection for 10 minutes, so this update was skipped. The next scheduled update will try again, or double-click 'Run tracker.cmd' to update now."
  exit 1
}

$start = Get-Date
$p = Start-Process -FilePath 'powershell.exe' -PassThru -WindowStyle Hidden `
       -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $root 'Update-Jobs.ps1')`"") `
       -RedirectStandardOutput $log -RedirectStandardError $errLog
$finished = $p.WaitForExit([int]($LimitMinutes * 60 * 1000))

$status = 'ok'; $detail = ''
if (-not $finished) {
  & taskkill.exe /PID $p.Id /T /F | Out-Null      # stop the refresh and anything it started
  $status = 'timeout'
  $last = (Get-Content $log -ErrorAction SilentlyContinue | Where-Object { $_ -match '\S' } | Select-Object -Last 1)
  $detail = "Stopped after $LimitMinutes minutes." + $(if ($last) { " Last step finished: $($last.Trim())" } else { '' })
} else {
  $p.WaitForExit()
  # a run that saved fresh dashboard data counts as a success, even if its exit code says otherwise
  $fresh = (Test-Path (Join-Path $dataDir 'jobs-data.js')) -and ((Get-Item (Join-Path $dataDir 'jobs-data.js')).LastWriteTime -ge $start)
  if ($p.ExitCode -ne 0 -and -not $fresh) { $status = 'failed'; $detail = (Get-Content $errLog -ErrorAction SilentlyContinue | Select-Object -First 3) -join ' ' }
}
$minutes = [Math]::Round(((Get-Date) - $start).TotalMinutes, 1)

# record the run for the dashboard + a simple history
$rec = [ordered]@{ at = $start.ToString('yyyy-MM-ddTHH:mm:ss'); minutes = $minutes; limit = $LimitMinutes; status = $status; detail = $detail }
[IO.File]::WriteAllText((Join-Path $dataDir 'run-status.js'), 'window.RUN_STATUS = ' + ($rec | ConvertTo-Json -Compress) + ';', $utf8)
$hist = Join-Path $dataDir 'run-history.csv'
if (-not (Test-Path $hist)) { [IO.File]::WriteAllText($hist, "started,minutes,limit,status,detail`r`n", $utf8) }
[IO.File]::AppendAllText($hist, ('{0},{1},{2},{3},"{4}"' -f $rec.at, $minutes, $LimitMinutes, $status, ($detail -replace '"', "'")) + "`r`n", $utf8)

# publish to the shared website (GitHub Pages), if it's been set up. Also after a failed or over-time
# refresh, so people using the website see the warning banner instead of silently old data.
if (Test-Path (Join-Path $root 'site-publish\.git')) {
  $pubLog = Join-Path $dataDir 'last-publish.log'
  $pp = Start-Process -FilePath 'powershell.exe' -PassThru -WindowStyle Hidden -Wait `
          -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$(Join-Path $root 'Publish-Site.ps1')`"") `
          -RedirectStandardOutput $pubLog -RedirectStandardError (Join-Path $dataDir 'last-publish-errors.log')
  if ($pp.ExitCode -ne 0) {
    Show-Alert 'Job tracker website not updated' "Today's jobs didn't upload to the shared website. See data\last-publish-errors.log in the tracker folder. A common cause is an expired GitHub sign-in: double-click 'Publish now.cmd' to sign in again."
  }
}

if ($status -eq 'timeout') {
  Show-Alert 'Job tracker refresh ran over time' "Today's refresh passed the $LimitMinutes-minute limit and was stopped. Some companies didn't update today; the dashboard still shows yesterday's roles for them."
} elseif ($status -eq 'failed') {
  Show-Alert 'Job tracker refresh failed' "Today's refresh stopped with an error after $minutes min. See data\last-run-errors.log in the tracker folder."
}
