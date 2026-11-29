<#
  Check-Boards.ps1  -  health check for every job board in companies.json
  For each board it confirms that:
    1. the board loads,
    2. it has open jobs (0 can be legitimate, but is flagged so you can look), and
    3. its postings actually name the company, which catches a board that belongs to a
       different company with a similar name (e.g. "Umbra" housewares vs. Umbra space).
  Writes data\board-check.csv and prints a summary. Takes a few minutes; nothing is changed.

  Run:  powershell -ExecutionPolicy Bypass -File .\Check-Boards.ps1
#>
param([string]$Only)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$utf8 = New-Object System.Text.UTF8Encoding($false)
$companies = [IO.File]::ReadAllText((Join-Path $root 'companies.json'), $utf8) | ConvertFrom-Json

# one line per board: company | unit | ats | id
$boards = foreach ($c in $companies) {
  if ($Only -and $c.name -ne $Only) { continue }
  $srcs = if ($c.sources) { @($c.sources) } else { @([pscustomobject]@{ ats = $c.ats; id = $c.id; unit = '' }) }
  foreach ($s in $srcs) { [pscustomobject]@{ company = $c.name; unit = "$($s.unit)"; ats = $s.ats; id = $s.id } }
}

$check = {
  param($b)
  $ProgressPreference = 'SilentlyContinue'
  [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
  $UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) job-tracker-check'
  $utf8 = New-Object System.Text.UTF8Encoding($false)
  function Get-Raw($u, $m = 'GET', $body = $null) {
    $p = @{ Uri = $u; Method = $m; UseBasicParsing = $true; TimeoutSec = 40; UserAgent = $UA }
    if ($body) { $p.Body = $body; $p.ContentType = 'application/json' }
    $utf8.GetString((Invoke-WebRequest @p).RawContentStream.ToArray())
  }
  function J($u, $m = 'GET', $body = $null) { $o = Get-Raw $u $m $body | ConvertFrom-Json; $o }
  function Strip($s) { ([Net.WebUtility]::HtmlDecode(([Net.WebUtility]::HtmlDecode("$s") -replace '<[^>]+>', ' ')) -replace '\s+', ' ') }

  # name variants to look for, e.g. "Relativity Space" -> "Relativity Space", "Relativity"
  $bare = ($b.company -replace '\s*\(.*?\)', '').Trim()
  $short = ($bare -replace '(?i)\s+(space( systems)?|labs?|ai|inc|industries|technologies|systems|aerospace|robotics|computing|power|safety|detection|manufacturing|elements|orbital|supersonic|outpost|martin|grumman|dynamics|allen hamilton|ingalls)$', '').Trim()
  $web = $bare -replace '(?i)\.(aero|ai|io|space|co)$', ''        # "Electra.aero" -> "Electra"
  $tokens = @($bare, $short, $web, ($bare -replace '[\s.:]', ''), $b.unit) | Where-Object { $_ -and $_.Length -ge 3 } | Select-Object -Unique
  $tokens = @($tokens) + @($tokens | ForEach-Object { $_.ToUpper() }) | Select-Object -Unique   # many brands write their name in capitals (WHOOP, ICEYE)
  $tokens = @($tokens) + @(($bare -replace '[\s.:]', '').ToLower())                              # web-address form, e.g. "lockheedmartin"
  $extra = @{ 'Govini' = @('Air', 'Govini'); 'RTX' = @('RTX', 'Raytheon', 'Collins', 'Pratt'); 'Huntington Ingalls (HII)' = @('HII', 'Huntington Ingalls', 'Newport News', 'Ingalls');
              'Oura' = @('Oura', 'ŌURA'); 'Boeing (Defense)' = @('Boeing'); 'Airbus U.S. (Defense)' = @('Airbus'); 'Red 6' = @('Red 6', 'Red6', 'RED6') }
  if ($extra.ContainsKey($b.company)) { $tokens = $extra[$b.company] }

  $count = 0; $text = ''; $evidence = ''; $sample = ''
  try {
    switch ($b.ats) {
      'greenhouse' {
        $meta = J "https://boards-api.greenhouse.io/v1/boards/$($b.id)"; $evidence = "board name: $($meta.name)"
        $jobs = @((J "https://boards-api.greenhouse.io/v1/boards/$($b.id)/jobs?content=true").jobs); $count = $jobs.Count
        $text = "$($meta.name) " + (($jobs | Select-Object -First 5 | ForEach-Object { Strip $_.content }) -join ' '); $sample = $jobs[0].title }
      'ashby' {
        $jobs = @((J "https://api.ashbyhq.com/posting-api/job-board/$($b.id)").jobs); $count = $jobs.Count
        $text = ($jobs | Select-Object -First 5 | ForEach-Object { $_.descriptionPlain }) -join ' '; $sample = $jobs[0].title }
      'lever' {
        $jobs = @(J "https://api.lever.co/v0/postings/$($b.id)?mode=json"); $count = $jobs.Count
        $text = ($jobs | Select-Object -First 5 | ForEach-Object { "$($_.descriptionPlain) $($_.additionalPlain)" }) -join ' '; $sample = $jobs[0].text }
      'workday' {
        $h, $t, $site = $b.id -split '\|'
        $r = J "https://$h/wday/cxs/$t/$site/jobs" 'POST' '{"appliedFacets":{},"limit":5,"offset":0,"searchText":""}'; $count = [int]$r.total
        $first = $r.jobPostings | Select-Object -First 2
        $text = ($first | ForEach-Object { Strip (J "https://$h/wday/cxs/$t/$site$($_.externalPath)").jobPostingInfo.jobDescription }) -join ' '
        $evidence = "Workday tenant: $t"; $sample = $first[0].title }
      'rippling' {
        $jobs = @(J "https://api.rippling.com/platform/api/ats/v1/board/$($b.id)/jobs"); $count = $jobs.Count
        if ($count) { $d = J "https://api.rippling.com/platform/api/ats/v1/board/$($b.id)/jobs/$($jobs[0].uuid)"; $text = Strip "$($d.description.company) $($d.description.role) $($d.companyName) $($d.name)" }
        $sample = $jobs[0].name }
      'pinpoint' {
        $jobs = @((J "https://$($b.id).pinpointhq.com/postings.json").data); $count = $jobs.Count
        $text = ($jobs | Select-Object -First 5 | ForEach-Object { Strip $_.description }) -join ' '; $sample = $jobs[0].title }
      'applicantpro' {
        $sub, $dom = $b.id -split '\|'
        $jobs = @((J "https://$sub.applicantpro.com/core/jobs/$($dom)?getParams=%7B%22isInternal%22%3A0%7D").data.jobs); $count = $jobs.Count
        $text = Strip (Get-Raw "https://$sub.applicantpro.com/jobs/"); $sample = $jobs[0].title }
      'talentbrew' {
        $h = (Get-Raw "$($b.id)/search-jobs/results?ActiveFacetID=0&CurrentPage=1&RecordsPerPage=15&SearchResultsModuleName=Search+Results&SearchFiltersModuleName=Search+Filters&SortCriteria=0&SortDirection=0&SearchType=5" 'GET' | ConvertFrom-Json).results
        $count = [int]([regex]::Match($h, 'data-total-results="(\d+)"').Groups[1].Value); $text = "$($b.id) " + (Strip (Get-Raw $b.id)); $evidence = "site: $($b.id)" }
      'successfactors' {
        $html = Get-Raw "$($b.id)/search/?q=&startrow=0"; $count = [int](([regex]::Match($html, 'of\s*<b>\s*([\d,]+)')).Groups[1].Value -replace ',', '')
        $text = Strip $html; $evidence = "site: $($b.id)" }
      'icims' {
        $null = Invoke-WebRequest -UseBasicParsing "https://$($b.id).icims.com/jobs/search?ss=1" -UserAgent $UA -SessionVariable sess -TimeoutSec 40
        $html = $utf8.GetString((Invoke-WebRequest -UseBasicParsing "https://$($b.id).icims.com/jobs/search?pr=0&in_iframe=1" -UserAgent $UA -WebSession $sess -TimeoutSec 40).RawContentStream.ToArray())
        $count = ([regex]::Matches($html, 'iCIMS_JobCardItem')).Count; $text = Strip $html; $evidence = "first page: $count jobs" }
      'eightfold' {
        $sub, $dom = $b.id -split '\|'
        $r = J "https://$sub.eightfold.ai/api/pcsx/search?domain=$dom&query=&location=&start=0"; $count = [int]$r.data.count
        $text = "$dom " + (($r.data.positions | ForEach-Object { $_.department }) -join ' '); $evidence = "company domain: $dom"; $sample = $r.data.positions[0].name }
      'gem' {
        $jobs = @(J "https://api.gem.com/job_board/v0/$($b.id)/job_posts/"); $count = $jobs.Count
        $text = ($jobs | Select-Object -First 5 | ForEach-Object { $_.content_plain }) -join ' '; $sample = $jobs[0].title }
      'breezy' {
        $jobs = @(J "https://$($b.id).breezy.hr/json"); $count = $jobs.Count
        $text = (($jobs | Select-Object -First 3 | ForEach-Object { $_.company.name }) -join ' '); $evidence = "company: $($jobs[0].company.name)"; $sample = $jobs[0].name }
      'bamboohr' {
        $r = J "https://$($b.id).bamboohr.com/careers/list"; $count = [int]$r.meta.totalCount
        $text = Strip (Get-Raw "https://$($b.id).bamboohr.com/careers"); $sample = $r.result[0].jobOpeningName }
      'workable' {
        $r = J "https://apply.workable.com/api/v1/widget/accounts/$($b.id)?details=false"; $count = @($r.jobs | ForEach-Object { $_.shortcode } | Select-Object -Unique).Count
        $text = "$($r.name) " + (Strip $r.description); $evidence = "account: $($r.name)"; $sample = $r.jobs[0].title }
      'paylocity' {
        $html = Get-Raw "https://recruiting.paylocity.com/recruiting/jobs/All/$($b.id)"
        $count = ([regex]::Matches($html, '"JobId"')).Count; $text = Strip $html }
      default { throw "unknown ats $($b.ats)" }
    }
    $hit = $tokens | Where-Object { $text -cmatch ('(?<![A-Za-z])' + [regex]::Escape($_) + '(?![a-z])') } | Select-Object -First 1
    $status = if ($count -eq 0) { 'EMPTY' } elseif ($hit) { 'OK' } else { 'CHECK' }
    [pscustomobject]@{ company = $b.company; unit = $b.unit; ats = $b.ats; id = $b.id; status = $status; jobs = $count; namedAs = "$hit"; evidence = $evidence; sample = "$sample" }
  } catch {
    [pscustomobject]@{ company = $b.company; unit = $b.unit; ats = $b.ats; id = $b.id; status = 'ERROR'; jobs = 0; namedAs = ''; evidence = $_.Exception.Message; sample = '' }
  }
}

# Lockheed's site limits request speed, so run at most 8 checks at a time
$pool = [RunspaceFactory]::CreateRunspacePool(1, 8); $pool.Open()
$running = foreach ($b in $boards) { $ps = [PowerShell]::Create().AddScript($check).AddArgument($b); $ps.RunspacePool = $pool; [pscustomobject]@{ ps = $ps; h = $ps.BeginInvoke() } }
$results = foreach ($r in $running) { $r.ps.EndInvoke($r.h); $r.ps.Dispose() }
$pool.Close()

$csv = Join-Path $root 'data\board-check.csv'
$results | Select-Object company, unit, ats, id, status, jobs, namedAs, evidence, sample | Export-Csv $csv -NoTypeInformation -Encoding UTF8
$results | Group-Object status | Sort-Object Name | ForEach-Object { "{0,-6} {1,3} board(s)" -f $_.Name, $_.Count }
''
$results | Where-Object { $_.status -ne 'OK' } | ForEach-Object { "{0,-6} {1,-28} {2,-12} {3,-40} jobs={4} {5} {6}" -f $_.status, ($_.company + $(if ($_.unit) { " / $($_.unit)" } else { '' })), $_.ats, $_.id, $_.jobs, $_.evidence, $_.sample }
"Full results: $csv"
