<#
  Cloud-Run.ps1  (what GitHub runs at 8 AM and 5 PM Eastern; see .github\workflows\update-jobs.yml)
  The cloud version of Run-Daily.ps1:
    1. runs Update-Jobs.ps1 (with more time for reading qualifications than the laptop had),
    2. records the run for the dashboard (data\run-status.js) and in data\run-history.csv,
    3. builds the website files into _site\ (the workflow then publishes them to GitHub Pages).
  If something goes wrong, GitHub emails the repository owner and the dashboard shows a warning banner.
#>
param([double]$QualsMinutes = 15, [double]$MaxRunMinutes = 40)

$ErrorActionPreference = 'Stop'
$root    = Split-Path -Parent $MyInvocation.MyCommand.Path
$dataDir = Join-Path $root 'data'
if (-not (Test-Path $dataDir)) { New-Item -ItemType Directory $dataDir | Out-Null }
$utf8 = New-Object System.Text.UTF8Encoding($false)

$start = Get-Date
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'Update-Jobs.ps1') -QualsMinutes $QualsMinutes -MaxRunMinutes $MaxRunMinutes
$code = $LASTEXITCODE
$fresh = (Test-Path (Join-Path $dataDir 'jobs-data.js')) -and ((Get-Item (Join-Path $dataDir 'jobs-data.js')).LastWriteTime -ge $start)
$status = if ($fresh) { 'ok' } else { 'failed' }
$detail = if ($fresh) { '' } else { "Update-Jobs.ps1 stopped with exit code $code before saving new data (details in the GitHub Actions log)" }
$minutes = [Math]::Round(((Get-Date) - $start).TotalMinutes, 1)

$rec = [ordered]@{ at = $start.ToString('yyyy-MM-ddTHH:mm:ss'); minutes = $minutes; limit = 60; status = $status; detail = $detail; where = 'cloud' }
[IO.File]::WriteAllText((Join-Path $dataDir 'run-status.js'), 'window.RUN_STATUS = ' + ($rec | ConvertTo-Json -Compress) + ';', $utf8)
$hist = Join-Path $dataDir 'run-history.csv'
if (-not (Test-Path $hist)) { [IO.File]::WriteAllText($hist, "started,minutes,limit,status,detail`r`n", $utf8) }
[IO.File]::AppendAllText($hist, ('{0},{1},{2},{3},"{4}"' -f $rec.at, $minutes, 60, $status, ("cloud. $detail" -replace '"', "'")) + "`r`n", $utf8)

# build the website (also after a failure, so visitors see the warning banner rather than silently old data)
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $root 'Publish-Site.ps1') -OutDir (Join-Path $root '_site')
if ($LASTEXITCODE) { throw 'Building the website files failed' }

Write-Host "Run finished: $status after $minutes min"
if (-not $fresh) { exit 1 }   # marks the GitHub run as failed, which emails the owner
exit 0
