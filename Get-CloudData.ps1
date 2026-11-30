<#
  Get-CloudData.ps1
  Downloads the latest job data from GitHub (the "tracker-data" branch that the twice-daily cloud update
  saves) into this folder's data\ folder, so dashboard.html opened from this computer shows the same
  roles as the website. Read-only: it never uploads anything.
  Run:  powershell -ExecutionPolicy Bypass -File .\Get-CloudData.ps1     (or double-click "Run tracker.cmd")
#>
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$git  = (Get-Command git -ErrorAction SilentlyContinue).Source
if (-not $git) { $git = 'C:\Program Files\Git\cmd\git.exe' }
if (-not (Test-Path $git)) { throw 'Git is not installed. Install "Git for Windows" (free) from git-scm.com first.' }
if (-not (Test-Path (Join-Path $root '.git'))) { throw 'This folder is not connected to the GitHub repository (no .git folder). See HANDOFF.md.' }

& $git -C $root fetch -q --depth 1 origin tracker-data
if ($LASTEXITCODE) { throw 'Could not download the data from GitHub (check the internet connection).' }
$data = Join-Path $root 'data'
New-Item -ItemType Directory -Force $data | Out-Null
$gitDir = Join-Path $root '.git'
Push-Location $data
try {
  & $git "--git-dir=$gitDir" --work-tree=. checkout FETCH_HEAD -- .
  if ($LASTEXITCODE) { throw 'Could not unpack the data.' }
} finally { Pop-Location }
& $git -C $root reset -q    # leave the code's file list exactly as it was
Write-Host "Latest job data downloaded: $((& $git -C $root log -1 --format=%s FETCH_HEAD))"
