<#
  Publish-Site.ps1
  Uploads the dashboard to GitHub Pages so anyone with the link can use it.

  Only the website files are published: dashboard.html (as index.html) and the job data it reads.
  Your job history, logs, 👍/👎 vote files and scripts stay on this computer.

  The GitHub repository holds just the latest copy of the site (each upload replaces the previous
  one instead of piling up daily history), so it never grows large.

  Setup (once):  powershell -ExecutionPolicy Bypass -File .\Publish-Site.ps1 -Repo https://github.com/<user>/<repo>.git
  After that:    powershell -ExecutionPolicy Bypass -File .\Publish-Site.ps1      (Run-Daily.ps1 does this automatically)
#>
param(
  [string]$Repo,
  [string]$OutDir   # build the website files into this folder and stop (used by the GitHub cloud update)
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path

# Since Nov 29, 2026 the website is updated by GitHub (see .github\workflows\update-jobs.yml and HANDOFF.md).
# Uploading from this computer would overwrite the code on GitHub, so it's switched off.
if (-not $OutDir -and (Test-Path (Join-Path $root '.github\workflows\update-jobs.yml'))) {
  Write-Host 'The website now updates itself on GitHub twice a day, so nothing is uploaded from this computer.'
  Write-Host 'To update it right now: GitHub repository > Actions > "Update jobs" > Run workflow (see HANDOFF.md).'
  exit 0
}

# --- the website files (index.html = dashboard.html, the data it reads, the PDF reader) ---
function Copy-SiteFiles($dest) {
  New-Item -ItemType Directory -Force (Join-Path $dest 'data') | Out-Null
  Copy-Item (Join-Path $root 'dashboard.html') (Join-Path $dest 'index.html') -Force
  Copy-Item (Join-Path $root 'firebase-config.js') (Join-Path $dest 'firebase-config.js') -Force -ErrorAction SilentlyContinue   # sign-in settings
  foreach ($f in 'jobs-data.js', 'places.js', 'run-status.js', 'quals-index.js') {
    $src = Join-Path $root "data\$f"; if (Test-Path $src) { Copy-Item $src (Join-Path $dest "data\$f") -Force }
  }
  # each company's posted qualifications (for "Compare my resume"); mirror the folder so removed companies disappear
  $qSrc = Join-Path $root 'data\quals'; $qDst = Join-Path $dest 'data\quals'
  if (Test-Path $qDst) { Remove-Item $qDst -Recurse -Force }
  if (Test-Path $qSrc) { New-Item -ItemType Directory -Force $qDst | Out-Null; Copy-Item (Join-Path $qSrc '*.js') $qDst -Force }
  # the PDF reader used to read resumes in the visitor's browser (pdf.js by Mozilla, Apache-2.0)
  $lDst = Join-Path $dest 'lib\pdfjs'; New-Item -ItemType Directory -Force $lDst | Out-Null
  foreach ($f in 'pdf.classic.js', 'pdf.worker.classic.js', 'LICENSE') {
    $src = Join-Path $root "lib\pdfjs\$f"; if (Test-Path $src) { Copy-Item $src (Join-Path $lDst $f) -Force }
  }
  Set-Content -Path (Join-Path $dest '.nojekyll') -Value '' -Encoding Ascii      # serve files as-is
}
if ($OutDir) {
  if (Test-Path $OutDir) { Remove-Item $OutDir -Recurse -Force }
  Copy-SiteFiles $OutDir
  Write-Host "Website files built in $OutDir"
  exit 0
}

$pub  = Join-Path $root 'site-publish'
$git  = (Get-Command git -ErrorAction SilentlyContinue).Source
if (-not $git) { $git = 'C:\Program Files\Git\cmd\git.exe' }
if (-not (Test-Path $git)) { throw 'Git is not installed. Install "Git for Windows" from git-scm.com first.' }
function G { & $git -C $pub @args; if ($LASTEXITCODE) { throw "git $($args -join ' ') failed" } }

# --- first-time setup: a separate folder that holds only the website ---
if (-not (Test-Path (Join-Path $pub '.git'))) {
  if (-not $Repo) { throw 'First run needs the repository address: -Repo https://github.com/<user>/<repo>.git' }
  New-Item -ItemType Directory -Force $pub | Out-Null
  & $git init -q -b main $pub
  G remote add origin $Repo
} elseif ($Repo) { G remote set-url origin $Repo }
$owner = ([regex]::Match((& $git -C $pub remote get-url origin), 'github\.com[/:]([^/]+)/')).Groups[1].Value
G config user.name  "$owner"
G config user.email "$owner@users.noreply.github.com"     # GitHub's private no-reply address, so no personal email is published
G config core.autocrlf false                               # publish files exactly as they are

# --- copy the website files ---
Copy-SiteFiles $pub
$readme = "# Georgetown National Security Tech Job Tracker`r`n`r`nNon-engineering roles at NatSec100 defense-tech companies, the defense primes and other defense tech.`r`nOpen the site: https://$($owner.ToLower()).github.io/$((Split-Path -Leaf ((& $git -C $pub remote get-url origin) -replace '\.git$', '')))/`r`n`r`nThis repository is generated automatically each morning; edits here are overwritten.`r`n"
[IO.File]::WriteAllText((Join-Path $pub 'README.md'), $readme, (New-Object System.Text.UTF8Encoding($false)))

# --- one fresh commit holding the latest site, replacing the previous upload ---
$stamp = (Get-Date).ToString('yyyy-MM-dd HH:mm')
G checkout -q --orphan publish-tmp
G add -A
G commit -q -m "Job data as of $stamp"
& $git -C $pub show-ref --verify --quiet refs/heads/main
if ($LASTEXITCODE -eq 0) { G branch -D -q main }
G branch -m main
G push -q --force origin main
G gc -q --prune=now
Write-Host "Published job data as of $stamp"
