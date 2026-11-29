<#
  Update-Jobs.ps1
  Pulls every open job from each company's hiring platform (see companies.json),
  remembers when each job was first seen (data\jobs-db.json), applies the title
  filters in filters.json, and writes data\jobs-data.js for dashboard.html.

  Run:  powershell -ExecutionPolicy Bypass -File .\Update-Jobs.ps1
        add  -Only "Leidos"   to refresh a single company
        add  -RebuildOnly     to re-apply filters.json without downloading anything
#>
param(
  [string]$Only,        # optional: run a single company by name, e.g. -Only "Anduril"
  [switch]$RebuildOnly, # skip fetching; just re-apply filters.json to saved history (fast)
  [double]$QualsMinutes = 3,  # time allowed per run for reading qualifications of new roles (see Quals.ps1)
  [switch]$QualsOnly,   # skip the job boards; only read qualifications (use with e.g. -QualsMinutes 90 to catch up)
  [double]$MaxRunMinutes = 21   # stop reading qualifications once the run has taken this long
)
if ($QualsOnly) { $RebuildOnly = $true }
$runStart = Get-Date

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$root    = Split-Path -Parent $MyInvocation.MyCommand.Path
$dataDir = Join-Path $root 'data'
if (-not (Test-Path $dataDir)) { New-Item -ItemType Directory $dataDir | Out-Null }
$dbPath     = Join-Path $dataDir 'jobs-db.json'
$jsPath     = Join-Path $dataDir 'jobs-data.js'
$statusPath = Join-Path $dataDir 'status.json'
$detailPath = Join-Path $dataDir 'detail-cache.json'
$today   = (Get-Date).ToString('yyyy-MM-dd')
$runAt   = (Get-Date).ToString('yyyy-MM-ddTHH:mm')   # when this run started (for "new in the last 24 / 72 hours")
$utf8    = New-Object System.Text.UTF8Encoding($false)
$UA      = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) job-tracker'

# (assigning first makes PowerShell 5.1 unroll JSON arrays into separate items)
# write to a temp file, then swap it in, so a run that's stopped mid-save never leaves a half-written file
function Save-Text($path, $text, $enc = $utf8) {
  $tmp = "$path.tmp"
  [IO.File]::WriteAllText($tmp, $text, $enc)
  # ([NullString]::Value = "no backup file"; a plain $null becomes "" in PowerShell, which Windows rejects)
  if (Test-Path $path) { [IO.File]::Replace($tmp, $path, [NullString]::Value) } else { [IO.File]::Move($tmp, $path) }
}
function Read-JsonFile($path) { $o = [IO.File]::ReadAllText($path, $utf8) | ConvertFrom-Json; $o }
function Html($s) { if ($null -eq $s) { '' } else { ([Net.WebUtility]::HtmlDecode(($s -replace '<[^>]+>', ' ')) -replace '\s+', ' ').Trim() } }

function Get-Text($url, $session = $null, $headers = $null) {
  $p = @{ Uri = $url; UseBasicParsing = $true; TimeoutSec = 60; UserAgent = $UA }
  if ($session) { $p.WebSession = $session }
  if ($headers) { $p.Headers = $headers }
  for ($try = 1; $try -le 3; $try++) {
    try { return $utf8.GetString((Invoke-WebRequest @p).RawContentStream.ToArray()) }
    catch { if ($try -eq 3) { throw }; Start-Sleep -Seconds (2 * $try) }
  }
}

function Get-Json($url, $method = 'GET', $body = $null, $headers = $null) {
  $p = @{ Uri = $url; Method = $method; UseBasicParsing = $true; TimeoutSec = 60; UserAgent = $UA }
  if ($body)    { $p.Body = $body; $p.ContentType = 'application/json' }
  if ($headers) { $p.Headers = $headers }
  for ($try = 1; $try -le 3; $try++) {
    try {
      $r = Invoke-WebRequest @p
      return ($utf8.GetString($r.RawContentStream.ToArray()) | ConvertFrom-Json)
    } catch {
      if ($try -eq 3) { throw }
      Start-Sleep -Seconds (2 * $try)
    }
  }
}

function To-Date($v) {
  if (-not $v) { return $null }
  try { return ([datetime]$v).ToString('yyyy-MM-dd') } catch { return $null }
}

function Join-Parts { ((@($args) | Where-Object { $_ }) -join ' / ') }

function New-Job($id, $title, $loc, $url, $dept, $posted, $type, $sig = $null, $html = $null) {
  # html = the posting's description, when the job list includes it (kept only for roles the dashboard shows)
  $keep = if ($html -and (Get-Category "$title")) { "$html" } else { $null }
  [pscustomobject]@{ id = "$id"; title = ("$title").Trim(); location = "$loc"; url = [Net.WebUtility]::HtmlDecode("$url"); dept = "$dept"; posted = $posted; type = "$type"; sig = $sig; html = $keep }
}

# ---------- MBA-fit signals pulled from a job's description / pay fields ----------
# Returns a small object: edu (grad|bachelor|hs), yrs (min years asked), payMin/payMax (annual USD), hourly (bool)
function Get-Signals($text, $payMin = $null, $payMax = $null, $unit = '') {
  $t = "$text"
  $sig = [ordered]@{}
  if ($t) {
    if     ($t -match "(?i)\bMBA\b|master'?s degree|masters degree|advanced degree|graduate degree|\bM\.?B\.?A\b") { $sig.edu = 'grad' }
    elseif ($t -match "(?i)bachelor'?s|\bB\.?[AS]\.?\b|4[- ]year degree|four[- ]year degree|undergraduate degree")  { $sig.edu = 'bachelor' }
    elseif ($t -match '(?i)high school diploma|\bGED\b|high school or equivalent')                                   { $sig.edu = 'hs' }
    $y = [regex]::Match($t, '(?i)(\d{1,2})\s*\+?\s*(?:-|–|to)?\s*(?:\d{1,2}\s*)?(?:or more\s+|plus\s+)?(?:years|yrs)\b[^.]{0,60}?experience')
    if ($y.Success -and [int]$y.Groups[1].Value -le 25) { $sig.yrs = [int]$y.Groups[1].Value }
    if ($t -match '(?i)per hour|/\s?hr\b|/\s?hour|hourly (rate|pay|wage)|non-exempt') { $sig.hourly = $true }
    if (-not $payMin) {
      $r = [regex]::Match($t, '(?i)\$\s?(\d[\d,]*(?:\.\d+)?)\s*(k)?\s*(?:per hour|an hour|/\s?h(?:ou)?r)?\s*(?:USD)?\s*(?:[-–—]|to)\s*(?:USD\s*)?\$?\s?(\d[\d,]*(?:\.\d+)?)\s*(k)?(?!\s*(?:m\b|b\b|million|billion))')
      if ($r.Success) {
        $a = [double]($r.Groups[1].Value -replace ','); if ($r.Groups[2].Value) { $a *= 1000 }
        $b = [double]($r.Groups[3].Value -replace ','); if ($r.Groups[4].Value -or ($r.Groups[2].Value -and $b -lt 1000)) { $b *= 1000 }
        if ($a -gt 0 -and $b -ge $a) { $payMin = $a; $payMax = $b }
      }
    }
  }
  if ($payMin) {
    $pMin = [double]$payMin; $pMax = if ($payMax) { [double]$payMax } else { $pMin }
    if ($unit -match '(?i)hour' -or $pMax -lt 300) { $sig.hourly = $true; $pMin *= 2080; $pMax *= 2080 }   # hourly -> rough annual
    # only trust it as salary if it's an hourly rate or a plausible annual figure (not e.g. a $5k-$10k bonus)
    if ($pMin -ge 1000 -and ($sig.hourly -or $pMax -ge 20000)) { $sig.payMin = [int]$pMin; $sig.payMax = [int]$pMax }
  }
  if ($sig.Count) { [pscustomobject]$sig } else { $null }
}
function Text-Of($s) { if ($null -eq $s) { '' } else { Html ([Net.WebUtility]::HtmlDecode("$s")) } }

# ---------- one fetcher per hiring platform ----------
function Fetch-Greenhouse($id) {
  (Get-Json "https://boards-api.greenhouse.io/v1/boards/$id/jobs?content=true").jobs | ForEach-Object {
    $dept = (@($_.departments) | ForEach-Object { $_.name }) -join ' / '
    New-Job $_.id $_.title $_.location.name $_.absolute_url $dept (To-Date $_.first_published) '' (Get-Signals (Text-Of $_.content)) $_.content
  }
}
function Fetch-Ashby($id) {
  (Get-Json "https://api.ashbyhq.com/posting-api/job-board/$($id)?includeCompensation=true").jobs | Where-Object { $_.isListed -ne $false } | ForEach-Object {
    $sig = Get-Signals ("$($_.compensation.compensationTierSummary) " + $_.descriptionPlain)
    New-Job $_.id $_.title $_.location $_.jobUrl (Join-Parts $_.department $_.team) (To-Date $_.publishedAt) $_.employmentType $sig $(if ($_.descriptionHtml) { $_.descriptionHtml } else { $_.descriptionPlain })
  }
}
function Fetch-Lever($id) {
  Get-Json "https://api.lever.co/v0/postings/$($id)?mode=json" | ForEach-Object {
    $posted = if ($_.createdAt) { ([datetime]'1970-01-01').AddMilliseconds($_.createdAt).ToString('yyyy-MM-dd') } else { $null }
    $text = "$($_.descriptionPlain) " + ((@($_.lists) | ForEach-Object { "$($_.text) $(Html $_.content)" }) -join ' ') + " $($_.additionalPlain)"
    $sig  = Get-Signals $text $_.salaryRange.min $_.salaryRange.max $_.salaryRange.interval
    $html = "$($_.description)" + ((@($_.lists) | ForEach-Object { "<h3>$($_.text)</h3><ul>$($_.content)</ul>" }) -join '') + "$($_.additional)"
    New-Job $_.id $_.text $_.categories.location $_.hostedUrl (Join-Parts $_.categories.department $_.categories.team) $posted $_.categories.commitment $sig $html
  }
}

# Workday caps any one search at 2,000 results. When a board is that big (or when
# skipTechFamilies is on) we search one job family at a time instead, skipping the
# technical families listed in filters.json -> skipJobFamilies.
function Fetch-Workday($id, $src) {
  $wdHost, $tenant, $site = $id -split '\|'
  $api = "https://$wdHost/wday/cxs/$tenant/$site/jobs"
  $page = {
    param($facets, $offset)
    $body = '{"appliedFacets":' + ($facets | ConvertTo-Json -Depth 4 -Compress) + ',"limit":20,"offset":' + $offset + ',"searchText":""}'
    Get-Json $api 'POST' $body
  }
  $first = & $page @{} 0
  $fam   = @(($first.facets | Where-Object { $_.facetParameter -eq 'jobFamilyGroup' }).values)
  $split = ($fam.Count -gt 0) -and ($src.skipTechFamilies -or [int]$first.total -ge 2000)
  if ($split) {
    $skip = if ($src.skipTechFamilies) { $filters.skipJobFamilies } else { $null }
    $groups = @(foreach ($f in $fam) {
      if ($skip -and $f.descriptor -match $skip) { continue }
      @{ facets = @{ jobFamilyGroup = @($f.id) }; dept = (($f.descriptor -replace '\s*<[^>]*>\s*$', '') -replace '^NGC - ', ''); count = [int]$f.count }
    })
  } else {
    $groups = @(@{ facets = @{}; dept = ''; count = [int]$first.total })
  }
  $seen = @{}; $out = New-Object Collections.Generic.List[object]
  foreach ($g in $groups) {
    $offset = 0
    do {
      $r = if (-not $split -and $offset -eq 0) { $first } else { & $page $g.facets $offset }
      foreach ($j in $r.jobPostings) {
        if (-not $j.externalPath) { continue }                 # Workday occasionally lists a posting with no address; skip just that one
        if ($seen.ContainsKey($j.externalPath)) { continue }
        $seen[$j.externalPath] = $true
        $posted = $null
        if ($j.postedOn -match 'Today') { $posted = $today }
        elseif ($j.postedOn -match 'Yesterday') { $posted = (Get-Date).AddDays(-1).ToString('yyyy-MM-dd') }
        elseif ($j.postedOn -match '(\d+)\+? Days? Ago') {
          $posted = (Get-Date).AddDays(-[int]$matches[1]).ToString('yyyy-MM-dd')
          if ($j.postedOn -match '\+') { $posted = "$posted or earlier" }
        }
        $loc = ($j.locationsText -split '\s*~\s*')[0]   # RTX-style "GB-PLY-PLYMOUTH ~ street ~ bldg" -> first part
        $out.Add((New-Job $j.externalPath $j.title $loc "https://$wdHost/en-US/$site$($j.externalPath)" $g.dept $posted ''))
      }
      $offset += 20
    } while ($r.jobPostings.Count -gt 0 -and $offset -lt $g.count -and $offset -lt 2000)
  }
  $out
}

# Workday job description check (used for "Boeing - defense only").
$detailCache = @{}
if (Test-Path $detailPath) { (Read-JsonFile $detailPath).PSObject.Properties | ForEach-Object { $detailCache[$_.Name] = [bool]$_.Value } }
$descMemo = @{}   # descriptions fetched during this run (so one request serves both checks)
$timeTypeMemo = @{}   # Workday's "Full time" / "Part time", read from the same request
$descHtmlMemo = @{}   # the description as HTML, also from the same request
function Get-WorkdayText($id, $externalPath) {
  $key = "$id|$externalPath"
  if ($descMemo.ContainsKey($key)) { return $descMemo[$key] }
  $wdHost, $tenant, $site = $id -split '\|'
  $d = Get-Json "https://$wdHost/wday/cxs/$tenant/$site$externalPath"
  $timeTypeMemo[$key] = "$($d.jobPostingInfo.timeType)"
  $descHtmlMemo[$key] = "$($d.jobPostingInfo.jobDescription)"   # for the qualifications (Quals.ps1)
  $descMemo[$key] = Text-Of $d.jobPostingInfo.jobDescription
  $descMemo[$key]
}
function Test-WorkdayDescription($id, $externalPath, $pattern) {
  $key = "$id|$externalPath"
  if ($detailCache.ContainsKey($key)) { return $detailCache[$key] }
  try { $ok = [bool]((Get-WorkdayText $id $externalPath) -match $pattern) }
  catch { return $true }   # if the detail can't be read, keep the job rather than hide it
  $detailCache[$key] = $ok
  $ok
}

# MBA-fit signals for Workday roles: one description request per matching role, then cached for good.
$sigCache = @{}
$sigPath = Join-Path $dataDir 'signals-cache.json'
if (Test-Path $sigPath) { (Read-JsonFile $sigPath).PSObject.Properties | ForEach-Object { $sigCache[$_.Name] = $_.Value } }
$SIG_VERSION = 2   # bump when Get-Signals changes, so saved results are re-read
function Get-WorkdaySignals($id, $externalPath) {
  $key = "$id|$externalPath"
  if ($sigCache.ContainsKey($key) -and $sigCache[$key].ver -eq $SIG_VERSION) { return $sigCache[$key] }
  try { $s = Get-Signals (Get-WorkdayText $id $externalPath) } catch { return $null }   # try again next run
  if (-not $s) { $s = [pscustomobject]@{ none = $true } }
  if ($timeTypeMemo[$key]) { $s | Add-Member -Force NoteProperty tt $timeTypeMemo[$key] }
  $s | Add-Member -Force NoteProperty ver $SIG_VERSION
  $sigCache[$key] = $s
  $s
}

function Fetch-Rippling($id) {
  Get-Json "https://api.rippling.com/platform/api/ats/v1/board/$id/jobs" | ForEach-Object {
    New-Job $_.uuid $_.name $_.workLocation.label $_.url $_.department.label $null ''
  }
}
function Fetch-Pinpoint($id) {
  (Get-Json "https://$id.pinpointhq.com/postings.json").data | ForEach-Object {
    $text = Html "$($_.description) $($_.key_responsibilities) $($_.skills_knowledge_expertise) $($_.benefits)"
    $sig  = Get-Signals $text $_.compensation_minimum $_.compensation_maximum $_.compensation_frequency
    $html = "$($_.description)<h3>Responsibilities</h3>$($_.key_responsibilities)<h3>Requirements</h3>$($_.skills_knowledge_expertise)"
    New-Job $_.id $_.title $_.location.name $_.url $_.job.department.name $null $_.employment_type_text $sig $html
  }
}
function Fetch-ApplicantPro($id) {
  $sub, $domainId = $id -split '\|'
  (Get-Json "https://$sub.applicantpro.com/core/jobs/$($domainId)?getParams=%7B%22isInternal%22%3A0%7D").data.jobs | ForEach-Object {
    $min = ("$($_.minSalary)" -replace '[^\d.]', ''); $max = ("$($_.maxSalary)" -replace '[^\d.]', '')
    $sig = Get-Signals "$($_.payDetails) $($_.payTypeFrame)" $(if ($min) { [double]$min }) $(if ($max) { [double]$max }) "$($_.payTypeFrame) $($_.payType)"
    New-Job $_.id $_.title $_.jobLocation $_.jobUrl $_.orgTitle (To-Date $_.startDateRef) $_.employmentType $sig
  }
}

# Radancy / TalentBrew career sites (e.g. careers.l3harris.com). id = site base incl. language, e.g. https://careers.l3harris.com/en
function Fetch-TalentBrew($base) {
  $origin = ([Uri]$base).GetLeftPart('Authority')
  $out = New-Object Collections.Generic.List[object]
  $pageNo = 1; $pages = 1
  do {
    $u = "$base/search-jobs/results?ActiveFacetID=0&CurrentPage=$pageNo&RecordsPerPage=100&Distance=50&RadiusUnitType=0&Keywords=&Location=&ShowRadius=False&IsPagination=False&FacetType=0&SearchResultsModuleName=Search+Results&SearchFiltersModuleName=Search+Filters&SortCriteria=0&SortDirection=0&SearchType=5"
    $h = (Get-Json $u 'GET' $null @{ 'X-Requested-With' = 'XMLHttpRequest' }).results
    if ($pageNo -eq 1) { $pages = [int]([regex]::Match($h, 'data-total-pages="(\d+)"').Groups[1].Value); if ($pages -lt 1) { $pages = 1 } }
    foreach ($m in [regex]::Matches($h, '(?s)<a href="([^"]+)" data-job-id="(\d+)"[^>]*>\s*<h2>(.*?)</h2>(.*?)</a>')) {
      $rest = $m.Groups[4].Value
      $cat  = [regex]::Match($rest, 'job-category">([^<]*)').Groups[1].Value
      $loc  = [regex]::Match($rest, 'job-location[^"]*">([^<]*)').Groups[1].Value
      $out.Add((New-Job $m.Groups[2].Value (Html $m.Groups[3].Value) (Html $loc) "$origin$($m.Groups[1].Value)" (Html $cat) $null ''))
    }
    $pageNo++
  } while ($pageNo -le $pages -and $pageNo -le 100)
  $out
}

# SAP SuccessFactors career sites (e.g. careers.huntingtoningalls.com). id = site base URL.
function Fetch-SuccessFactors($base) {
  $out = New-Object Collections.Generic.List[object]
  $startrow = 0; $total = 0; $size = 25
  do {
    $html = Get-Text "$base/search/?q=&sortColumn=referencedate&sortDirection=desc&startrow=$startrow"
    if ($startrow -eq 0) {
      $m = [regex]::Match($html, 'Results\s*<b>\s*(\d+)\D+?(\d+)\s*</b>\s*of\s*<b>\s*([\d,]+)')
      $total = [int]($m.Groups[3].Value -replace ',', ''); $size = [Math]::Max(1, [int]$m.Groups[2].Value - [int]$m.Groups[1].Value + 1)
    }
    $rows = $html -split 'class="data-row' | Select-Object -Skip 1
    foreach ($row in $rows) {
      $a = [regex]::Match($row, 'href="(/job/[^"]*?/(\d+)/)"[^>]*class="jobTitle-link"[^>]*>([^<]*)<')
      if (-not $a.Success) { $a = [regex]::Match($row, 'class="jobTitle-link"[^>]*href="(/job/[^"]*?/(\d+)/)"[^>]*>([^<]*)<') }
      if (-not $a.Success) { continue }
      $loc  = [regex]::Match($row, '(?s)class="jobLocation">\s*(.*?)\s*</span>').Groups[1].Value
      $date = [regex]::Match($row, '(?s)class="jobDate[^"]*">\s*([^<]*?)\s*<').Groups[1].Value
      $out.Add((New-Job $a.Groups[2].Value (Html $a.Groups[3].Value) (Html $loc) "$base$($a.Groups[1].Value)" '' (To-Date $date) ''))
    }
    $startrow += $size
  } while ($rows.Count -gt 0 -and $startrow -lt $total -and $startrow -lt 5000)
  $out
}

# iCIMS job portals (e.g. careers-gdeb.icims.com). id = portal subdomain, e.g. careers-gdeb
function Fetch-ICIMS($sub) {
  $base = "https://$sub.icims.com"
  $null = Invoke-WebRequest -UseBasicParsing "$base/jobs/search?ss=1" -UserAgent $UA -SessionVariable sess -TimeoutSec 60
  $out = New-Object Collections.Generic.List[object]
  $pr = 0; $pages = 1
  do {
    $html = Get-Text "$base/jobs/search?pr=$pr&in_iframe=1" $sess
    if ($pr -eq 0) { $pages = [int]([regex]::Match($html, 'Page\s*\d+\s*of\s*(\d+)').Groups[1].Value); if ($pages -lt 1) { $pages = 1 } }
    foreach ($card in ($html -split 'iCIMS_JobCardItem' | Select-Object -Skip 1)) {
      $a = [regex]::Match($card, 'href="(https://[^"]+?/jobs/(\d+)/[^"]+?/job)[^"]*"[^>]*title="[^"]*?-\s*([^"]*)"')
      if (-not $a.Success) { continue }
      $loc = Html ([regex]::Match($card, '(?s)Locations?</(?:span|dt)>.*?<span\s*>\s*([^<]+?)\s*</span>').Groups[1].Value)
      if ($loc -match '^([A-Z]{2})-([A-Z]{2})-(.+)$') { $loc = "$($matches[3]), $($matches[2]), $($matches[1])" }   # US-CT-Groton -> Groton, CT, US
      $cat  = Html ([regex]::Match($card, '(?s)(?:Category|Job Function)</dt>\s*<dd[^>]*>\s*<span\s*>\s*([^<]+?)\s*</span>').Groups[1].Value)
      $date = [regex]::Match($card, 'title="(\d{1,2}/\d{1,2}/\d{4})').Groups[1].Value
      $out.Add((New-Job $a.Groups[2].Value (Html $a.Groups[3].Value) $loc $a.Groups[1].Value $cat (To-Date $date) '' (Get-Signals (Html $card))))
    }
    $pr++
  } while ($pr -lt $pages -and $pr -lt 200)
  $out
}

# Eightfold career sites (e.g. lockheedmartin.eightfold.ai). id = "subdomain|domain".
# These rate-limit, so we only ask for the functional areas in src.careerAreas and pause between pages.
function Fetch-Eightfold($id, $src) {
  $sub, $domain = $id -split '\|'
  $base = "https://$sub.eightfold.ai"
  $areas = (@($src.careerAreas) | ForEach-Object { '&filter_career_area=' + [uri]::EscapeDataString($_) }) -join ''
  $delay = if ($src.delaySeconds) { [double]$src.delaySeconds } else { 2 }
  $out = New-Object Collections.Generic.List[object]
  $start = 0; $total = 0
  do {
    $u = "$base/api/pcsx/search?domain=$domain&query=&location=&start=$start&sort_by=timestamp$areas"
    $j = $null
    foreach ($wait in 0, 30, 60, 120) {           # back off politely if the site says "try again later"
      if ($wait) { Start-Sleep -Seconds $wait }
      try { $j = Get-Json $u; break } catch { if ($wait -eq 120) { throw } }
    }
    if ($start -eq 0) { $total = [int]$j.data.count }
    $batch = @($j.data.positions)
    foreach ($p in $batch) {
      $posted = if ($p.postedTs) { ([datetime]'1970-01-01').AddSeconds([double]$p.postedTs).ToLocalTime().ToString('yyyy-MM-dd') } else { $null }
      $locs = @($p.locations); $loc = ($locs | Select-Object -First 3) -join '; '; if ($locs.Count -gt 3) { $loc += " +$($locs.Count - 3) more" }
      $sig = Get-Signals "$($p.efcustomTextCustpayrange) $($p.efcustomTextLevelofexperience)"
      $type = if ($p.efcustomTextLevelofexperience -match '(?i)intern') { 'Intern' } else { '' }
      $out.Add((New-Job $p.id $p.name $loc "$base/careers/job/$($p.id)" $p.department $posted $type $sig))
    }
    $start += [Math]::Max(1, $batch.Count)
    Start-Sleep -Seconds $delay
  } while ($batch.Count -gt 0 -and $start -lt $total -and $start -lt 5000)
  $out
}

# Gem job boards (jobs.gem.com/<board>). id = board name, e.g. nominal
function Fetch-Gem($id) {
  Get-Json "https://api.gem.com/job_board/v0/$id/job_posts/" | ForEach-Object {
    $loc  = if ($_.location.name) { $_.location.name } else { (@($_.offices) | ForEach-Object { $_.name }) -join '; ' }
    $dept = (@($_.departments) | ForEach-Object { $_.name }) -join ' / '
    $type = if ($_.employment_type -match 'intern') { 'Intern' } else { '' }
    New-Job $_.id $_.title $loc $_.absolute_url $dept (To-Date $_.first_published_at) $type (Get-Signals $_.content_plain) $(if ($_.content) { $_.content } else { $_.content_plain })
  }
}
# Breezy HR boards (<company>.breezy.hr). id = subdomain
function Fetch-Breezy($id) {
  Get-Json "https://$id.breezy.hr/json" | ForEach-Object {
    $sal = "$($_.salary)"
    New-Job $_.id $_.name $_.location.name $_.url "$($_.department)" (To-Date $_.published_date) $_.type.name (Get-Signals $sal)
  }
}
# BambooHR career sites (<company>.bamboohr.com/careers). id = subdomain
function Fetch-BambooHR($id) {
  (Get-Json "https://$id.bamboohr.com/careers/list").result | ForEach-Object {
    $loc = Join-Parts $_.location.city $_.location.state; if ($_.isRemote) { $loc = (Join-Parts $loc 'Remote') }
    New-Job $_.id $_.jobOpeningName ($loc -replace ' / ', ', ') "https://$id.bamboohr.com/careers/$($_.id)" $_.departmentLabel $null $_.employmentStatusLabel
  }
}
# Workable (apply.workable.com/<account>). id = account. One posting can be listed once per location; merge them.
function Fetch-Workable($id) {
  $by = [ordered]@{}
  foreach ($j in (Get-Json "https://apply.workable.com/api/v1/widget/accounts/$($id)?details=false").jobs) {
    $loc = Join-Parts $j.city $j.state; $loc = $loc -replace ' / ', ', '
    if ($j.telecommuting) { $loc = if ($loc) { "$loc; Remote" } else { 'Remote' } }
    if ($by.Contains($j.shortcode)) { if ($loc -and $by[$j.shortcode].location -notlike "*$loc*") { $by[$j.shortcode].location += "; $loc" } }
    else { $by[$j.shortcode] = New-Job $j.shortcode $j.title $loc $j.url $j.department (To-Date $j.published_on) $j.employment_type }
  }
  $by.Values
}
# Paylocity recruiting pages (recruiting.paylocity.com/recruiting/jobs/All/<guid>). id = the guid
function Fetch-Paylocity($id) {
  $html = Get-Text "https://recruiting.paylocity.com/recruiting/jobs/All/$id"
  $m = [regex]::Match($html, '(?s)pageData\s*=\s*(\{.*?\});\s*\r?\n')
  if (-not $m.Success) { throw 'Paylocity page format changed (no pageData)' }
  ($m.Groups[1].Value | ConvertFrom-Json).Jobs | Where-Object { -not $_.IsInternal } | ForEach-Object {
    $loc = if ($_.JobLocation.City) { Join-Parts $_.JobLocation.City $_.JobLocation.State } else { $_.LocationName }
    New-Job $_.JobId $_.JobTitle ($loc -replace ' / ', ', ') "https://recruiting.paylocity.com/recruiting/jobs/Details/$($_.JobId)" "$($_.HiringDepartment)" (To-Date $_.PublishedDate) '' (Get-Signals "$($_.Description)") "$($_.Description)"
  }
}

function Get-CareersUrl($s) {
  switch ($s.ats) {
    'greenhouse'     { "https://job-boards.greenhouse.io/$($s.id)" }
    'ashby'          { "https://jobs.ashbyhq.com/$($s.id)" }
    'lever'          { "https://jobs.lever.co/$($s.id)" }
    'workday'        { $h, $t, $site = $s.id -split '\|'; "https://$h/$site" }
    'rippling'       { "https://ats.rippling.com/$($s.id)/jobs" }
    'pinpoint'       { "https://$($s.id).pinpointhq.com" }
    'applicantpro'   { "https://$(($s.id -split '\|')[0]).applicantpro.com/jobs/" }
    'talentbrew'     { "$($s.id)/search-jobs" }
    'successfactors' { "$($s.id)/search/" }
    'icims'          { "https://$($s.id).icims.com/jobs/search" }
    'eightfold'      { "https://$(($s.id -split '\|')[0]).eightfold.ai/careers" }
    'gem'            { "https://jobs.gem.com/$($s.id)" }
    'breezy'         { "https://$($s.id).breezy.hr/" }
    'bamboohr'       { "https://$($s.id).bamboohr.com/careers" }
    'workable'       { "https://apply.workable.com/$($s.id)/" }
    'paylocity'      { "https://recruiting.paylocity.com/recruiting/jobs/All/$($s.id)" }
  }
}

# ---------- load config + history ----------
$companies = Read-JsonFile (Join-Path $root 'companies.json')
$filters   = Read-JsonFile (Join-Path $root 'filters.json')
$db = @{}
if (Test-Path $dbPath) {
  foreach ($j in (Read-JsonFile $dbPath)) { $db[$j.key] = $j }
}

$rxOpt     = [Text.RegularExpressions.RegexOptions]::IgnoreCase
$rxExclude = New-Object Text.RegularExpressions.Regex($filters.exclude, $rxOpt)
$rxIntern  = New-Object Text.RegularExpressions.Regex($filters.internship, $rxOpt)
$rxCats    = $filters.categories | ForEach-Object { [pscustomobject]@{ name = $_.name; rx = (New-Object Text.RegularExpressions.Regex($_.pattern, $rxOpt)) } }

function Get-Category($title) {
  if ($rxExclude.IsMatch($title)) { return $null }
  foreach ($c in $rxCats) { if ($c.rx.IsMatch($title)) { return $c.name } }
  return $null
}

# qualifications for the resume matcher (skills.json + Quals.ps1)
. (Join-Path $root 'Quals.ps1')

# ---------- MBA-fit score (rules live in filters.json -> mbaFit) ----------
$fit = $filters.mbaFit
$fitTitleRules  = @($fit.titleRules  | ForEach-Object { [pscustomobject]@{ rx = (New-Object Text.RegularExpressions.Regex($_.pattern, $rxOpt)); points = [int]$_.points; reason = $_.reason } })
$fitInternRules = @($fit.internships | ForEach-Object { [pscustomobject]@{ rx = (New-Object Text.RegularExpressions.Regex($_.pattern, $rxOpt)); points = [int]$_.points; reason = $_.reason } })

function Get-MbaFit($title, $category, $isIntern, $sig) {
  $score = [int]$fit.base
  $why = New-Object Collections.Generic.List[string]
  $add = { param($pts, $reason) if ($pts) { $script:fitScore += $pts; $why.Add(('{0}{1} {2}' -f $(if ($pts -gt 0) { '+' } else { '' }), $pts, $reason)) } }
  $script:fitScore = $score
  $cp = $fit.categoryPoints.$category
  if ($cp) { & $add ([int]$cp) "$category" }
  foreach ($r in $fitTitleRules) { if ($r.rx.IsMatch($title)) { & $add $r.points $r.reason } }
  if ($isIntern) { foreach ($r in $fitInternRules) { if ($r.rx.IsMatch($title)) { & $add $r.points $r.reason; break } } }
  if ($sig -and -not $sig.none) {
    if ($sig.edu -eq 'grad') { & $add 15 'Asks for MBA / master''s' }
    elseif ($sig.edu -eq 'hs' -and -not $isIntern) { & $add -30 'High-school-level requirement' }
    if ($sig.hourly -and -not $isIntern) { & $add -30 'Hourly pay' }
    elseif ($sig.payMin -ge 100000) { & $add 10 ('Pay from ${0:n0}k' -f ($sig.payMin / 1000)) }
    elseif ($sig.payMax -and $sig.payMax -lt 70000 -and -not $isIntern) { & $add -20 ('Pay under $70k') }
    if ($null -ne $sig.yrs -and -not $isIntern) {
      if ($sig.yrs -ge 3 -and $sig.yrs -le 10) { & $add 5 "$($sig.yrs)+ yrs experience" }
      elseif ($sig.yrs -le 1) { & $add -10 'Entry level (0-1 yrs)' }
      elseif ($sig.yrs -ge 12) { & $add -5 "$($sig.yrs)+ yrs experience" }
    }
  }
  $s = $script:fitScore
  $tier = if ($s -ge [int]$fit.strong) { 'strong' } elseif ($s -ge [int]$fit.possible) { 'possible' } else { 'low' }
  [pscustomobject]@{ score = $s; tier = $tier; why = ($why -join '; ') }
}

# a company is either one board (ats + id) or several ("sources": [{ats, id, unit}, ...])
function Get-Sources($c) {
  if ($c.sources) { @($c.sources) } else { @([pscustomobject]@{ ats = $c.ats; id = $c.id; unit = $null; skipTechFamilies = $c.skipTechFamilies; descriptionMustMatch = $c.descriptionMustMatch; careerAreas = $c.careerAreas; delaySeconds = $c.delaySeconds }) }
}

# ---------- fetch ----------
$statusByName = [ordered]@{}
if (Test-Path $statusPath) {
  try { foreach ($s in @(Read-JsonFile $statusPath)) { if ($s.name -is [string]) { $statusByName[$s.name] = $s } } } catch { }
}

foreach ($c in $companies) {
  if ($RebuildOnly) { break }
  if ($Only -and $c.name -ne $Only) { continue }
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $sources  = Get-Sources $c
  $seenKeys = @{}; $okUnits = @{}; $errors = @(); $total = 0
  # first time we've ever fetched this company -> its current jobs are the baseline, not "new"
  $isBaseline = -not ($db.Values | Where-Object { $_.company -eq $c.name } | Select-Object -First 1)

  foreach ($src in $sources) {
    $unit = "$($src.unit)"
    try {
      $jobs = @(switch ($src.ats) {
        'greenhouse'     { Fetch-Greenhouse     $src.id }
        'ashby'          { Fetch-Ashby          $src.id }
        'lever'          { Fetch-Lever          $src.id }
        'workday'        { Fetch-Workday        $src.id $src }
        'rippling'       { Fetch-Rippling       $src.id }
        'pinpoint'       { Fetch-Pinpoint       $src.id }
        'applicantpro'   { Fetch-ApplicantPro   $src.id }
        'talentbrew'     { Fetch-TalentBrew     $src.id }
        'successfactors' { Fetch-SuccessFactors $src.id }
        'icims'          { Fetch-ICIMS          $src.id }
        'eightfold'      { Fetch-Eightfold      $src.id $src }
        'gem'            { Fetch-Gem            $src.id }
        'breezy'         { Fetch-Breezy         $src.id }
        'bamboohr'       { Fetch-BambooHR       $src.id }
        'workable'       { Fetch-Workable       $src.id }
        'paylocity'      { Fetch-Paylocity      $src.id }
        default          { throw "Unknown ats '$($src.ats)'" }
      })
      if ($src.descriptionMustMatch) {
        # only matching (non-engineering) titles need checking; the rest are never shown anyway
        $jobs = @($jobs | Where-Object { -not (Get-Category $_.title) -or (Test-WorkdayDescription $src.id $_.id $src.descriptionMustMatch) })
      }
      if ($src.ats -eq 'workday') {
        foreach ($j in $jobs) {
          if (Get-Category $j.title) {
            $j.sig = Get-WorkdaySignals $src.id $j.id
            if ($j.sig -and $j.sig.tt) { $j.type = $j.sig.tt }   # "Full time" / "Part time" (known for roles first seen after Nov 27, 2026)
            $hk = "$($src.id)|$($j.id)"; if ($descHtmlMemo.ContainsKey($hk)) { $j.html = $descHtmlMemo[$hk] }
          }
        }
      }
      $total += $jobs.Count
      $okUnits[$unit] = $true
      foreach ($j in $jobs) {
        $key  = if ($unit) { "$($c.name)|$unit|$($j.id)" } else { "$($c.name)|$($j.id)" }
        $dept = if ($unit) { Join-Parts $unit $j.dept } else { $j.dept }
        $seenKeys[$key] = $true
        if ($j.html -and (-not (Test-QualsFresh $key) -or $qualsCache[$key].pv -ne $QUALS_PARSE)) { try { $qualsCache[$key] = Get-Quals $j.html } catch { } }
        if ($db.ContainsKey($key)) {
          $e = $db[$key]
          $e.title = $j.title; $e.location = $j.location; $e.url = $j.url; $e.dept = $dept; $e.type = $j.type
          if ($j.posted) { $e.posted = $j.posted }
          if ($j.sig) { $e | Add-Member -Force NoteProperty sig $j.sig }
          $e.lastSeen = $today; $e.active = $true
          $e | Add-Member -Force NoteProperty closedOn $null
        } else {
          $db[$key] = [pscustomobject]@{
            key = $key; company = $c.name; unit = $unit; title = $j.title; location = $j.location; url = $j.url; dept = $dept
            type = $j.type; posted = $j.posted; firstSeen = $today; firstSeenAt = $runAt; lastSeen = $today; active = $true
            closedOn = $null; sig = $j.sig
            baseline = [bool]$isBaseline   # true = was already open when tracking started
          }
        }
      }
    } catch {
      $label = if ($unit) { "$unit" } else { $c.name }
      $errors += "$($label): $($_.Exception.Message)"
      Write-Warning "$($c.name) $unit : $($_.Exception.Message)"
    }
  }

  # anything we didn't see this time (from a board that loaded fine) has been taken down
  foreach ($e in @($db.Values | Where-Object { $_.company -eq $c.name -and $_.active -and -not $seenKeys.ContainsKey($_.key) })) {
    if ($okUnits.ContainsKey("$($e.unit)")) { $e.active = $false; $e | Add-Member -Force NoteProperty closedOn $today }
  }
  $statusByName[$c.name] = [pscustomobject]@{
    name = $c.name; rank = $c.rank; group = $(if ($c.group) { $c.group } else { 'natsec' })
    ok = ($errors.Count -eq 0); partial = ($errors.Count -gt 0 -and $okUnits.Count -gt 0)
    total = $total; error = $(if ($errors) { $errors -join '; ' } else { $null })
    careersUrl = (Get-CareersUrl $sources[0]); note = $c.note
  }
  Write-Host ("{0,-28} {1,5} jobs  ({2:n1}s){3}" -f $c.name, $total, $sw.Elapsed.TotalSeconds, $(if ($errors) { '  [' + $errors.Count + ' board(s) failed]' } else { '' }))
}

# ---------- save history ----------
if (-not $RebuildOnly) {
  Save-Text $dbPath (@($db.Values) | ConvertTo-Json -Depth 4 -Compress)
  $statusList = [object[]]@($statusByName.Keys | ForEach-Object { $statusByName[$_] })
  Save-Text $statusPath (ConvertTo-Json -InputObject $statusList -Depth 3 -Compress)
  Save-Text $detailPath ($detailCache | ConvertTo-Json -Compress)
  Save-Text $sigPath ($sigCache | ConvertTo-Json -Depth 3 -Compress)
}

# companies shown = those in companies.json, in file order, with their latest status
$order = 0
$status = foreach ($c in $companies) {
  $order++
  $s = $statusByName[$c.name]
  [pscustomobject]@{
    name = $c.name; rank = $c.rank; order = $order; group = $(if ($c.group) { $c.group } else { 'natsec' })
    ok = $(if ($s) { [bool]$s.ok } else { $false }); partial = $(if ($s) { [bool]$s.partial } else { $false })
    total = $(if ($s) { $s.total } else { 0 }); error = $(if ($s) { $s.error } else { 'Not fetched yet' })
    careersUrl = (Get-CareersUrl (Get-Sources $c)[0]); note = $c.note; website = $c.website
  }
}

# ---------- locations -> coordinates (for the dashboard's "within N miles" filter) ----------
# Uses data\places.js, built once from the US Census places list by Build-Places.ps1.
$placeIdx = @{}
$placesPath = Join-Path $dataDir 'places.js'
function Norm-Place($s) {
  $s = " $("$s".ToLower()) " -replace '\.', '' -replace '\s(saint|ste)\s', ' st ' -replace '\sft\s', ' fort ' -replace '\smt\s', ' mount ' -replace '[-_]', ' '
  ($s -replace '\s+', ' ').Trim()
}
if (Test-Path $placesPath) {
  $raw = [IO.File]::ReadAllText($placesPath, $utf8)
  $raw = $raw.Substring($raw.IndexOf('[')).TrimEnd().TrimEnd(';')
  $placeByName = @{}   # name -> biggest place with that name (for postings that give a city but no state)
  foreach ($p in ($raw | ConvertFrom-Json)) {
    $n = Norm-Place $p[0]; $ll = "$($p[2]),$($p[3])"
    $placeIdx["$n|$($p[1])"] = $ll
    $area = if ($p.Count -gt 4) { [int]$p[4] } else { 0 }
    if (-not $placeByName.ContainsKey($n)) { $placeByName[$n] = @{ ll = $ll; area = $area; count = 1 } }
    else { $placeByName[$n].count++; if ($placeByName[$n].area -lt $area) { $placeByName[$n].ll = $ll; $placeByName[$n].area = $area } }
    # consolidated cities: "Lexington-Fayette", "Nashville-Davidson", "Louisville/Jefferson County" -> also "Lexington" etc.
    if ($p[0] -match '^([^-/]+)[-/]') { $first = Norm-Place $matches[1]; if (-not $placeIdx.ContainsKey("$first|$($p[1])")) { $placeIdx["$first|$($p[1])"] = $ll } }
  }
}
# a few company shorthand names for places
$placeAlias = @{ 'space coast|FL' = 'cape canaveral|FL'; 'bay area|CA' = 'san francisco|CA'; 'dc|DC' = 'washington|DC'; 'national capital region|' = 'washington|DC'; 'dulles|VA' = 'sterling|VA';
  'honolulu|HI' = 'urban honolulu|HI'; 'honolulu|' = 'urban honolulu|HI'; 'new york city|' = 'new york|NY'; 'new york city|NY' = 'new york|NY'; 'nyc|' = 'new york|NY';
  'annapolis junction|MD' = 'fort meade|MD'; 'washington dc|' = 'washington|DC';
  # military bases and city neighborhoods that aren't separate census places
  'fort bragg|NC' = 'fayetteville|NC'; 'macdill afb|FL' = 'tampa|FL'; 'dayton wright patterson afb|OH' = 'dayton|OH'; 'wright patterson afb|OH' = 'dayton|OH';
  'northridge|CA' = 'los angeles|CA'; 'canoga park|CA' = 'los angeles|CA'; 'woodland hills|CA' = 'los angeles|CA'; 'van nuys|CA' = 'los angeles|CA';
  'san pedro|CA' = 'los angeles|CA'; 'patuxent river|MD' = 'lexington park|MD'; 'quantico|VA' = 'dumfries|VA'; 'joint base andrews|MD' = 'camp springs|MD';
  'schriever afb|CO' = 'colorado springs|CO'; 'peterson afb|CO' = 'colorado springs|CO'; 'hanscom afb|MA' = 'bedford|MA' }
# census "internal points" that sit far from where people work (San Francisco's includes the Farallon Islands)
$placeFix = @{ 'san francisco|CA' = '37.7749,-122.4194' }
foreach ($k in $placeFix.Keys) { $placeIdx[$k] = $placeFix[$k]; if ($placeByName) { $n = $k.Split('|')[0]; if ($placeByName.ContainsKey($n)) { $placeByName[$n].ll = $placeFix[$k] } } }
$stateAbbr = @{ 'alabama'='AL';'alaska'='AK';'arizona'='AZ';'arkansas'='AR';'california'='CA';'colorado'='CO';'connecticut'='CT';'delaware'='DE';
  'district of columbia'='DC';'florida'='FL';'georgia'='GA';'hawaii'='HI';'idaho'='ID';'illinois'='IL';'indiana'='IN';'iowa'='IA';'kansas'='KS';
  'kentucky'='KY';'louisiana'='LA';'maine'='ME';'maryland'='MD';'massachusetts'='MA';'michigan'='MI';'minnesota'='MN';'mississippi'='MS';
  'missouri'='MO';'montana'='MT';'nebraska'='NE';'nevada'='NV';'new hampshire'='NH';'new jersey'='NJ';'new mexico'='NM';'new york'='NY';
  'north carolina'='NC';'north dakota'='ND';'ohio'='OH';'oklahoma'='OK';'oregon'='OR';'pennsylvania'='PA';'rhode island'='RI';
  'south carolina'='SC';'south dakota'='SD';'tennessee'='TN';'texas'='TX';'utah'='UT';'vermont'='VT';'virginia'='VA';'washington'='WA';
  'west virginia'='WV';'wisconsin'='WI';'wyoming'='WY';'puerto rico'='PR' }
$validSt = @{}; foreach ($v in $stateAbbr.Values) { $validSt[$v] = $true }
function Find-Place($city, $st) {
  if (-not $city) { return $null }
  $c = Norm-Place ($city -replace '\(.*?\)', '' -replace '(?i)^greater\s+', '' -replace '(?i)\b(office|campus|hq|headquarters|metro( area)?|area)\b', '')
  if ($c -eq 'washington dc') { return $placeIdx['washington|DC'] }
  $k = "$c|$st"
  if ($placeAlias.ContainsKey($k)) { $k = $placeAlias[$k] }
  if ($placeIdx.ContainsKey($k)) { return $placeIdx[$k] }
  # "Houston" -> the biggest Houston, but only real cities (so a bare "London" doesn't land in London, KY)
  # (a name that exists in only one state, like "Redondo Beach", is always safe)
  if (-not $st -and $placeByName.ContainsKey($c) -and ($placeByName[$c].count -eq 1 -or $placeByName[$c].area -ge 40)) { return $placeByName[$c].ll }
  $null
}
# "Costa Mesa, California, United States" / "USA VA Arlington" / "US-AZ-TUCSON-801" / "Arlington, VA; Denver, CO" -> "lat,lon;lat,lon"
$geoMemo = @{}
function Get-Geo($loc) {
  $loc = "$loc"
  if ($geoMemo.ContainsKey($loc)) { return $geoMemo[$loc] }
  $pts = New-Object Collections.Generic.List[string]
  $remote = $loc -match '(?i)\bremote\b|virtual|telework|work from home|anywhere'
  $loc = $loc -replace '(?i)\bD\.\s?C\.', 'DC'      # "Washington, D.C." -> "Washington, DC"
  foreach ($seg in ($loc -split '\s*[;|]\s*|\s+/\s+')) {
    $s = (($seg -split '\s*~\s*')[0] -replace '\(.*?\)', '').Trim()               # RTX: "US-AZ-TUCSON-928 ~ street ~ bldg"
    $s = $s -replace '^(?i)(USA?|United States)\s+-\s+', '' -replace '^(?i)United States-', ''   # "USA - St. Charles, MO", "United States-Virginia-Dulles"
    $hit = $null
    if ($s -match '^(?i:USA?)\s+([A-Z]{2})\s+(.+)$')        { $hit = Find-Place $matches[2] $matches[1] }   # USA VA Arlington
    elseif ($s -match '^US-([A-Z]{2})-([^-]+)')               { $hit = Find-Place $matches[2] $matches[1] }   # US-AZ-TUCSON-801
    elseif ($s -match '^([A-Za-z ]+)-(.+)$' -and $stateAbbr[$matches[1].Trim().ToLower()]) { $hit = Find-Place $matches[2] $stateAbbr[$matches[1].Trim().ToLower()] }   # (United States-)Virginia-Dulles
    else {
      $parts = @($s -split '\s*,\s*' | Where-Object { $_ })
      if ($parts.Count -ge 2) {
        $city = $parts[0]
        foreach ($p in $parts[1..($parts.Count - 1)]) {
          $st = if ($p -match '^[A-Za-z]{2}$' -and $validSt.ContainsKey($p.ToUpper())) { $p.ToUpper() } else { $stateAbbr[$p.ToLower()] }
          if ($st) { $hit = Find-Place $city $st; break }
        }
        # "City, Country" outside the US -> leave unmatched; "City, US" or "City, United States" -> look up by name
        if (-not $hit -and $parts[-1] -match '^(?i)(US|USA|United States)$') { $hit = Find-Place $city $null }
      } elseif ($parts.Count -eq 1 -and $s -notmatch '(?i)\d+\s+locations|multiple|remote|united states|^usa?$') {
        $hit = Find-Place $s $null                                                                         # bare "Houston" / "Greater Seattle Area"
      }
    }
    if ($hit -and -not $pts.Contains($hit)) { $pts.Add($hit) }
  }
  $r = [pscustomobject]@{ geo = ($pts -join ';'); remote = [bool]$remote }
  $geoMemo[$loc] = $r
  $r
}

# ---------- thumbs up / down feedback ----------
# Exported vote files (natsec-job-feedback-*.json) are read from the tracker's "feedback" folder and,
# for convenience, from your Downloads folder. Several people's files are combined: more thumbs-up than thumbs-down = good fit.
$feedbackDir = Join-Path $root 'feedback'
if (-not (Test-Path $feedbackDir)) { New-Item -ItemType Directory $feedbackDir | Out-Null }
$fbFiles = @(Get-ChildItem $feedbackDir -Filter '*.json' -File -ErrorAction SilentlyContinue)
$dl = Join-Path $env:USERPROFILE 'Downloads'
if (Test-Path $dl) { $fbFiles += @(Get-ChildItem $dl -Filter 'natsec-job-feedback*.json' -File -ErrorAction SilentlyContinue) }
$voteSum = @{}; $voteInfo = @{}
foreach ($f in $fbFiles) {
  try { $fb = Read-JsonFile $f.FullName } catch { Write-Warning "Skipping unreadable feedback file $($f.Name)"; continue }
  if (-not $fb.votes) { continue }
  foreach ($p in $fb.votes.PSObject.Properties) {
    $v = [int]$p.Value.v; if ($v -eq 0) { continue }
    $voteSum[$p.Name] = [int]$voteSum[$p.Name] + [Math]::Sign($v)
    $voteInfo[$p.Name] = $p.Value
  }
}

# ---------- build dashboard data (filtered) ----------
$known  = @{}; foreach ($c in $companies) { $known[$c.name] = $true }
$cutoff = (Get-Date).AddDays(-30).ToString('yyyy-MM-dd')
$payFloor = $filters.payFloor; $belowFloor = 0
$rxAnyField = if ($filters.excludeAnyField) { New-Object Text.RegularExpressions.Regex($filters.excludeAnyField, $rxOpt) } else { $null }
$excludedAny = 0
$out = foreach ($e in $db.Values) {
  if (-not $known.ContainsKey($e.company)) { continue }
  if ($rxAnyField -and $rxAnyField.IsMatch("$($e.title) | $($e.dept) | $($e.type)")) { if ($e.active) { $excludedAny++ }; continue }   # e.g. SkillBridge
  $cat = Get-Category $e.title
  if (-not $cat) { continue }
  if (-not $e.active -and $e.closedOn -lt $cutoff) { continue }   # keep recently closed for 30 days
  $isIntern = $rxIntern.IsMatch($e.title) -or ($e.type -match 'intern')
  # pay floor (filters.json -> payFloor): drop full-time roles whose published pay tops out below it
  if ($payFloor -and -not $isIntern -and $e.sig -and -not $e.sig.none -and $e.sig.payMax) {
    $pm = [double]$e.sig.payMax
    $below = if ($e.sig.hourly) { ($pm / 2080) -lt [double]$payFloor.hourly } else { $pm -ge 20000 -and $pm -lt [double]$payFloor.annual }
    if ($below) { if ($e.active) { $belowFloor++ }; continue }
  }
  $f = Get-MbaFit $e.title $cat $isIntern $e.sig
  $vote = [Math]::Sign([int]$voteSum[$e.key])
  $g = Get-Geo $e.location
  $tier = if ($vote -gt 0) { 'strong' } elseif ($vote -lt 0) { 'low' } else { $f.tier }   # votes override the rules
  # job type: most boards don't say, and nearly every role here is full-time, so "full" unless the board or title says otherwise
  $jt = if ($isIntern) { 'intern' }
        elseif ($e.type -match '(?i)part' -or $e.title -match '(?i)\bpart[- ]?time\b') { 'part' }
        elseif ($e.type -match '(?i)contract|temporar|seasonal|fixed|per diem' -or $e.title -match '(?i)\b(temporary|seasonal)\b') { 'temp' }
        else { 'full' }
  [pscustomobject]@{
    key = $e.key; company = $e.company; title = $e.title; location = $e.location; url = $e.url; dept = $e.dept
    category = $cat; intern = [bool]$isIntern; jt = $jt; posted = $e.posted; firstSeen = $e.firstSeen; seenAt = $e.firstSeenAt
    lastSeen = $e.lastSeen; active = [bool]$e.active; closedOn = $e.closedOn; baseline = [bool]$e.baseline
    fit = $tier; ruleFit = $f.tier; fitScore = $f.score; fitWhy = $f.why; vote = $vote
    geo = $g.geo; remote = $g.remote
  }
}
$matchedBy = @{}; foreach ($o in $out) { if ($o.active) { $matchedBy[$o.company] = 1 + [int]$matchedBy[$o.company] } }
foreach ($s in $status) { $s | Add-Member NoteProperty matched ([int]$matchedBy[$s.name]) }
$payload = [pscustomobject]@{
  generated  = (Get-Date).ToString('yyyy-MM-ddTHH:mm:ss')
  categories = @($filters.categories | ForEach-Object { $_.name })
  groups     = $filters.groups
  companies  = @($status)
  jobs       = @($out)
}
Save-Text $jsPath ('window.JOB_DATA = ' + ($payload | ConvertTo-Json -Depth 5 -Compress) + ';')

# ---------- qualifications for the resume matcher (Quals.ps1) ----------
# a normal run stops reading postings by minute 21 (-MaxRunMinutes), so it stays inside Run-Daily's 25-minute limit
$qMin = if ($QualsOnly) { $QualsMinutes } elseif ($RebuildOnly) { 0 } else { [Math]::Min($QualsMinutes, $MaxRunMinutes - ((Get-Date) - $runStart).TotalMinutes) }
try {
  if ($qMin -gt 0) { Update-Quals $out $qMin }
  Write-QualsFiles $out
} catch { Write-Warning "Qualifications step failed: $($_.Exception.Message)" }

# ---------- feedback report: where the votes disagree with the rules (use it to tune filters.json -> mbaFit) ----------
$voted = @($out | Where-Object { $_.vote -ne 0 })
if ($voted.Count) {
  $agree    = @($voted | Where-Object { ($_.vote -gt 0 -and $_.ruleFit -eq 'strong') -or ($_.vote -lt 0 -and $_.ruleFit -eq 'low') })
  $missedUp = @($voted | Where-Object { $_.vote -gt 0 -and $_.ruleFit -ne 'strong' } | Sort-Object fitScore)
  $missedDn = @($voted | Where-Object { $_.vote -lt 0 -and $_.ruleFit -ne 'low' } | Sort-Object fitScore -Descending)
  # which rule reasons show up most often on roles people rejected / liked
  $reasonStats = @{}
  foreach ($r in $voted) {
    foreach ($why in ("$($r.fitWhy)" -split '; ' | Where-Object { $_ })) {
      $name = ($why -replace '^[+-]?\d+\s+', '')
      if (-not $reasonStats[$name]) { $reasonStats[$name] = [pscustomobject]@{ reason = $name; up = 0; down = 0 } }
      if ($r.vote -gt 0) { $reasonStats[$name].up++ } else { $reasonStats[$name].down++ }
    }
  }
  $lines = New-Object Collections.Generic.List[string]
  $lines.Add("MBA-fit feedback report  ($((Get-Date).ToString('yyyy-MM-dd HH:mm')))")
  $lines.Add("Votes on current roles: $($voted.Count)  (agree with rules: $($agree.Count), disagree: $($missedUp.Count + $missedDn.Count))")
  $lines.Add("Feedback files read: $($fbFiles.Count)")
  $lines.Add('')
  $lines.Add("Voted UP but the rules did NOT rate Strong  -> consider raising these patterns:")
  foreach ($r in $missedUp) { $lines.Add(("  [{0,-8} {1,3}] {2} @ {3}   <- {4}" -f $r.ruleFit, $r.fitScore, $r.title, $r.company, $r.fitWhy)) }
  $lines.Add('')
  $lines.Add("Voted DOWN but the rules showed it  -> consider a new negative rule:")
  foreach ($r in $missedDn) { $lines.Add(("  [{0,-8} {1,3}] {2} @ {3}   <- {4}" -f $r.ruleFit, $r.fitScore, $r.title, $r.company, $r.fitWhy)) }
  $lines.Add('')
  $lines.Add('Rule reasons on voted roles (thumbs up / down):')
  foreach ($s in ($reasonStats.Values | Sort-Object { $_.up + $_.down } -Descending)) { $lines.Add(("  {0,3} / {1,-3} {2}" -f $s.up, $s.down, $s.reason)) }
  [IO.File]::WriteAllText((Join-Path $dataDir 'feedback-report.txt'), ($lines -join "`r`n"), (New-Object Text.UTF8Encoding($true)))
}

$active = @($out | Where-Object active)
Write-Host ''
if ($rxAnyField) { Write-Host "Removed $excludedAny role(s) matching excludeAnyField (SkillBridge, etc.)" }
if ($payFloor) { Write-Host ("Removed {0} full-time role(s) paying under `${1:n0}/yr or `${2}/hr" -f $belowFloor, [double]$payFloor.annual, $payFloor.hourly) }
if ($voted.Count) { Write-Host "Feedback: $($voted.Count) voted roles from $($fbFiles.Count) file(s); $($missedUp.Count + $missedDn.Count) disagree with the rules (see data\feedback-report.txt)" }
Write-Host "Matching open roles: $($active.Count)  (internships: $(@($active | Where-Object intern).Count))"
Write-Host "New today: $(@($active | Where-Object { $_.firstSeen -eq $today -and -not $_.baseline }).Count)"
Write-Host "Dashboard: $(Join-Path $root 'dashboard.html')"
# finished and saved: report success even if a few companies couldn't be reached (those show in orange on the dashboard)
exit 0
